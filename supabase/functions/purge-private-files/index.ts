// CraftHive – deletes private files that are due (Data Privacy Act, RA 10173).
//
// Seller ID photos are deleted on seller.id_purge_date (30 days after the
// admin's decision). Replaced or removed ID and work photos, photos of deleted
// accounts, and verification uploads that were never sent are deleted the next
// night (database/11_verified_maker.sql and 17_id_purge_automation.sql).
//
// Each run:
//   1. sync_private_file_purge() brings the queue in line with the seller
//      table and queues verification photos that nothing points to;
//   2. deletes everything due from the private-files bucket, round after
//      round, until nothing is due (files that fail stay queued for tomorrow);
//   3. marks the files purged, which also clears seller.id_image_path;
//   4. records the run in private_file_purge_run.
//
// Deploy:  supabase functions deploy purge-private-files --no-verify-jwt
// Runs daily from the pg_cron job in database/16_security_fixes.sql, which also
// creates the secret it sends (in Vault). No function secret needs to be set.
import { createClient } from "jsr:@supabase/supabase-js@2";

const BUCKET = "private-files";
const PAGE = 500; // paths asked for per round
const BATCH = 100; // paths per Storage delete request
const MAX_ROUNDS = 20; // up to 10,000 files per run; any rest goes the next night

Deno.serve(async (req) => {
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });

  // Only the daily job may run this. It sends the secret kept in Vault
  // (database/16_security_fixes.sql); a CRON_SECRET function secret also works.
  const given = req.headers.get("x-cron-secret") ?? "";
  const envSecret = Deno.env.get("CRON_SECRET");
  let allowed = false;
  if (given && envSecret) allowed = given === envSecret;
  else if (given) {
    const { data } = await db.rpc("purge_secret_matches", { p_secret: given });
    allowed = data === true;
  }
  if (!allowed) return new Response("Forbidden", { status: 403 });

  const errors: string[] = [];

  // 1. Bring the queue up to date (needs database/17_id_purge_automation.sql).
  const { data: queued, error: syncError } = await db.rpc("sync_private_file_purge");
  if (syncError) errors.push(`sync: ${syncError.message}`);

  // 2–3. Delete what is due, then mark it purged.
  let due = 0;
  let purged = 0;
  const failed = new Set<string>();
  for (let round = 0; round < MAX_ROUNDS; round++) {
    const { data, error } = await db.rpc("due_private_files", { p_limit: PAGE + failed.size });
    if (error) {
      errors.push(`due: ${error.message}`);
      break;
    }
    // Files that failed earlier in this run are left for tomorrow.
    const paths = ((data as string[] | null) ?? []).filter((p) => !failed.has(p));
    if (paths.length === 0) break;
    due += paths.length;

    let done = 0;
    for (let i = 0; i < paths.length; i += BATCH) {
      const batch = paths.slice(i, i + BATCH);
      // remove() also succeeds for files that are already gone, which is what we want.
      const { error: removeError } = await db.storage.from(BUCKET).remove(batch);
      if (removeError) {
        batch.forEach((p) => failed.add(p));
        errors.push(`remove: ${removeError.message}`);
        continue;
      }
      const { data: n, error: markError } = await db.rpc("mark_private_files_purged", { p_paths: batch });
      if (markError) {
        batch.forEach((p) => failed.add(p));
        errors.push(`mark: ${markError.message}`);
        continue;
      }
      purged += (n as number) ?? 0;
      done += batch.length;
    }
    if (done === 0) break; // every batch failed: stop and try again tomorrow
  }

  // 4. Keep a record of the run.
  const error = errors.length ? [...new Set(errors)].join("; ") : null;
  const { error: logError } = await db.rpc("log_private_file_purge_run", {
    p_queued: queued ?? null,
    p_due: due,
    p_purged: purged,
    p_failed: failed.size,
    p_error: error,
  });
  if (logError) console.error("purge-private-files: could not record the run:", logError.message);
  if (error) console.error("purge-private-files:", error);

  return Response.json({ queued: queued ?? null, due, purged, failed: failed.size, error }, { status: error ? 500 : 200 });
});
