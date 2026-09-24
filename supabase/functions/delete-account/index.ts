import { admin, check, exchangeApple, finishDeletion, seal } from "../_shared/lifecycle.ts";

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return Response.json({ error: "POST required" }, { status: 405 });
  try {
    const jwt = request.headers.get("Authorization")?.replace(/^Bearer /i, "");
    if (!jwt) return Response.json({ error: "Sign in required" }, { status: 401 });
    const db = admin();
    // Validate with Auth, not a decode-only JWT operation and never a client-supplied user ID.
    const { data: { user }, error } = await db.auth.getUser(jwt);
    if (error || !user) return Response.json({ error: "Sign in required" }, { status: 401 });
    const body = await request.json();
    if (body.confirm !== "DELETE") return Response.json({ error: "Explicit deletion confirmation required" }, { status: 400 });
    const { data: existing, error: readError } = await db.from("account_deletion_jobs").select("*").eq("user_id", user.id).maybeSingle();
    check(readError);
    let job = existing;
    if (!job) {
      const subject = user.identities?.find(identity => identity.provider === "apple")?.identity_data?.sub;
      if (typeof subject !== "string" || typeof body.authorization_code !== "string" || body.authorization_code.length > 4096) {
        return Response.json({ error: "Authorize deletion again using Sign in with Apple." }, { status: 400 });
      }
      const token = await exchangeApple(body.authorization_code, subject);
      job = { user_id: user.id, encrypted_token: await seal(token), apple_revoked: false };
      check((await db.from("account_deletion_jobs").upsert(job, { onConflict: "user_id", ignoreDuplicates: true })).error);
      // A concurrent request may already have advanced the durable job.
      const { data, error: refreshedError } = await db.from("account_deletion_jobs").select("*").eq("user_id", user.id).single();
      check(refreshedError); job = data;
    }
    await finishDeletion(db, job);
    return Response.json({ deleted: true });
  } catch (error) {
    // Error text is bounded and contains no token, photo, email or step payload.
    const message = error instanceof Error ? error.message : "Deletion is pending; retry.";
    return Response.json({ error: message }, { status: 503 });
  }
});
