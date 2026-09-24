import { createClient, SupabaseClient } from "@supabase/supabase-js";
import { createRemoteJWKSet, importPKCS8, jwtVerify, SignJWT } from "jose";

export function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Server configuration missing: ${name}`);
  return value;
}
export function admin(): SupabaseClient {
  return createClient(required("SUPABASE_URL"), required("SUPABASE_SERVICE_ROLE_KEY"), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}
export function check(error: unknown): void { if (error) throw new Error("Server operation failed; retry deletion."); }
const appleKeys = createRemoteJWKSet(new URL("https://appleid.apple.com/auth/keys"));
export async function appleSecret(): Promise<string> {
  const key = await importPKCS8(required("APPLE_PRIVATE_KEY").replaceAll("\\n", "\n"), "ES256");
  return new SignJWT({}).setProtectedHeader({ alg: "ES256", kid: required("APPLE_KEY_ID") })
    .setIssuer(required("APPLE_TEAM_ID")).setSubject(required("APPLE_CLIENT_ID"))
    .setAudience("https://appleid.apple.com").setIssuedAt().setExpirationTime("5m").sign(key);
}
export async function exchangeApple(code: string, expectedSubject: string): Promise<string> {
  const response = await fetch("https://appleid.apple.com/auth/token", {
    method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: required("APPLE_CLIENT_ID"), client_secret: await appleSecret(), code, grant_type: "authorization_code" }),
  });
  if (!response.ok) throw new Error("Apple authorization expired. Authorize deletion with Apple again.");
  const tokens = await response.json();
  const { payload } = await jwtVerify(tokens.id_token, appleKeys, { issuer: "https://appleid.apple.com", audience: required("APPLE_CLIENT_ID") });
  if (payload.sub !== expectedSubject || typeof tokens.refresh_token !== "string") throw new Error("Apple identity does not match this account.");
  return tokens.refresh_token;
}
export async function revokeApple(token: string): Promise<void> {
  const response = await fetch("https://appleid.apple.com/auth/revoke", {
    method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: required("APPLE_CLIENT_ID"), client_secret: await appleSecret(), token, token_type_hint: "refresh_token" }),
  });
  if (!response.ok) throw new Error("Apple revocation is pending. The server will retry.");
}
async function encryptionKey() {
  const bytes = Uint8Array.from(atob(required("DELETION_TOKEN_KEY")), c => c.charCodeAt(0));
  if (bytes.length !== 32) throw new Error("Invalid deletion encryption key configuration.");
  return crypto.subtle.importKey("raw", bytes, "AES-GCM", false, ["encrypt", "decrypt"]);
}
export async function seal(token: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await encryptionKey(), new TextEncoder().encode(token)));
  return btoa(String.fromCharCode(...iv, ...ciphertext));
}
async function unseal(value: string): Promise<string> {
  const bytes = Uint8Array.from(atob(value), c => c.charCodeAt(0));
  return new TextDecoder().decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: bytes.slice(0, 12) }, await encryptionKey(), bytes.slice(12)));
}
export type DeletionJob = { user_id: string; encrypted_token: string | null; apple_revoked: boolean };
export async function finishDeletion(db: SupabaseClient, job: DeletionJob): Promise<void> {
  if (!job.apple_revoked) {
    if (!job.encrypted_token) throw new Error("Fresh Apple authorization is needed.");
    await revokeApple(await unseal(job.encrypted_token));
    const { error } = await db.from("account_deletion_jobs").update({ apple_revoked: true, encrypted_token: null }).eq("user_id", job.user_id);
    check(error);
  }
  // Storage API deletion removes actual bytes, not merely storage.objects rows.
  for (;;) {
    const { data, error } = await db.storage.from("avatars").list(job.user_id, { limit: 100 });
    check(error);
    if (!data?.length) break;
    check((await db.storage.from("avatars").remove(data.map(item => `${job.user_id}/${item.name}`))).error);
  }
  const { data: user, error: lookup } = await db.auth.admin.getUserById(job.user_id);
  if (lookup && lookup.status !== 404) check(lookup);
  if (user?.user) check((await db.auth.admin.deleteUser(job.user_id)).error);
  // Account cascade removes owned groups, memberships, snapshots, settings and sources.
  check((await db.from("account_deletion_jobs").delete().eq("user_id", job.user_id)).error);
}
