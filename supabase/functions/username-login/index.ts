// =============================================================================
// CraftHive – log in with a username (Supabase Edge Function "username-login")
//
// Before: the app turned a username into an email with the public database
// function email_for_username, so anyone, even without logging in, could look up
// any user's email address.
// Now: the app sends { username, password } here. The email is looked up on the
// server and never sent back; the caller only gets a session if the username and
// password are both right. An unknown username gets exactly the same answer as a
// wrong password (and goes through the same sign-in check), so this function
// does not reveal which usernames exist.
//
// Logging in with an email address still goes straight to Supabase Auth.
//
// Deploy with "Enforce JWT verification" OFF: the caller is not logged in yet.
// Needs database/16_security_fixes.sql (which closes email_for_username).
// =============================================================================
import { createClient } from "jsr:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status: number) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

// Same wording and code as Supabase Auth, so the app shows its usual message.
const WRONG = { code: "invalid_credentials", message: "Invalid login credentials" };

// Used when the username does not exist, so the request still goes through a
// real (failing) sign-in: same answer, same timing, same rate limit.
const NO_SUCH_USER = "no-such-user@crafthive.invalid";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
  if (req.method !== "POST") return json({ code: "method_not_allowed", message: "Use POST." }, 405);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ code: "bad_request", message: "The request body must be JSON." }, 400);
  }
  const username = typeof body?.username === "string" ? body.username.trim().toLowerCase() : "";
  const password = typeof body?.password === "string" ? body.password : "";
  if (!username || !password || username.length > 50 || password.length > 200) return json(WRONG, 400);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

  const { data, error } = await admin.from("users").select("email").eq("username", username).maybeSingle();
  if (error) {
    console.error("username lookup failed:", error.message);
    return json({ code: "server_error", message: "Something went wrong. Please try again." }, 500);
  }

  const res = await fetch(`${url}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { apikey: anonKey, "Content-Type": "application/json" },
    body: JSON.stringify({ email: (data?.email as string | undefined) ?? NO_SUCH_USER, password }),
  });
  const out = await res.json().catch(() => ({})) as Record<string, unknown>;

  if (!res.ok) {
    const code = (out.error_code ?? out.code ?? out.error ?? "invalid_credentials") as string;
    const message = (out.msg ?? out.error_description ?? out.message ?? WRONG.message) as string;
    return json({ code, message }, res.status);
  }

  // Only what the app needs to start the session; no email, no user details.
  return json({ refresh_token: out.refresh_token, access_token: out.access_token, expires_in: out.expires_in }, 200);
});
