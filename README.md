# CraftHive

CraftHive is an Android marketplace that connects local Filipino artisans with buyers of handmade and custom-made products. Buyers order ready-made items or request custom work, sellers answer with versioned quotes, payments are made by GCash or bank transfer and proven with a receipt, and CraftHive admins review Verified Makers and disputes.

| Folder | What is in it |
| --- | --- |
| `crafthive_app/` | The Flutter app. Start with `crafthive_app/README.md` (setup, screens, features). |
| `database/` | PostgreSQL on Supabase. Run the files in number order (`01`–`17`) in the SQL Editor. Do not run `03_seed.sql` on the live project. |
| `supabase/functions/` | Edge Functions: the CraftHive REST API (`api`), `scan-receipt`, `firebase-bridge`, `username-login`, `admin-accounts`, `purge-private-files`. |
| `firebase/` | Firestore and Realtime Database security rules. |
| `API_GUIDE.md` | The CraftHive REST API: endpoints, deploying and testing (Postman collection in `supabase/functions/api/`). |
| `FIREBASE_SETUP.md` | Connecting the app to Firebase. |

Group 9 — Cortez, Jose Gabriel · Ngo, Kyle Kirby · Pepito, Peterson
