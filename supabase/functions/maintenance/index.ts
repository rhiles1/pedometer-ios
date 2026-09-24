import { admin, check, finishDeletion, required } from "../_shared/lifecycle.ts";

Deno.serve(async (request: Request) => {
  // Dedicated scheduler secret, never distributed in the app.
  if (request.method !== "POST" || request.headers.get("Authorization") !== `Bearer ${required("MAINTENANCE_SECRET")}`) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }
  try {
    const db = admin();
    const { data: jobs, error } = await db.from("account_deletion_jobs").select("*").limit(100);
    check(error);
    let pending = 0;
    for (const job of jobs ?? []) {
      try { await finishDeletion(db, job); } catch { pending++; }
    }
    // Only sufficiently old, unreferenced objects qualify; an in-flight avatar upload gets a full day.
    const { data: orphans, error: orphanError } = await db.rpc("avatar_cleanup_candidates");
    check(orphanError);
    if (orphans?.length) check((await db.storage.from("avatars").remove(orphans.map((item: { name: string }) => item.name))).error);
    return Response.json({ pending_deletions: pending, removed_orphans: orphans?.length ?? 0 });
  } catch { return Response.json({ error: "Maintenance failed; retry." }, { status: 503 }); }
});
