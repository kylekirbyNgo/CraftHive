# CraftHive (Flutter app)

CraftHive is an Android marketplace for handmade and custom-made products. One account can both buy and sell.

Buyers browse and order handmade items, send custom-order requests and pay sellers by **GCash or bank transfer**, uploading the receipt as proof. Sellers run a store, quote custom work and confirm payments. CraftHive admins review Verified Maker applications and disputes.

## How it fits together

| Part | What it does | Where |
| --- | --- | --- |
| Flutter app | Android app (also runs in Chrome) | `crafthive_app/` |
| PostgreSQL on Supabase | Accounts, stores, listings, orders, payments, quotes, reviews, disputes; row-level security on every table | `database/01`–`17` |
| CraftHive REST API | `/api/v1/...` endpoints the app uses for catalog, stores, products, orders, payments, custom requests, quotes and reviews | `supabase/functions/api`, see `../API_GUIDE.md` |
| Other Edge Functions | `scan-receipt` (OCR.space), `firebase-bridge` (chat and notifications), `username-login`, `admin-accounts`, `purge-private-files` | `supabase/functions/` |
| Firebase | Chat, notifications, online status, saved items, recent searches | `firebase/` rules |

Keys: the Supabase **anon** key and the Firebase **web API key** in `lib/core/config/` are public by design (security comes from the database and Firebase rules). Secret keys (service role, OCR.space, Firebase service account) are only in Supabase → Edge Functions → Secrets, never in this repository.

## Run it

Requirements: Flutter 3.27 or newer (stable channel), Android Studio with an emulator or an Android phone with USB debugging on.

**1. One-time setup** (creates the `android/` and `web/` folders, adds the Internet permission, installs packages):

```bash
./setup.sh                                              # macOS / Linux
powershell -ExecutionPolicy Bypass -File .\setup.ps1     # Windows
```

**2. Run, test, build:**

```bash
flutter run                  # on a connected phone or emulator
flutter test                 # unit and widget tests in test/
flutter build apk --release  # APK at build/app/outputs/flutter-apk/app-release.apk
flutter run -d chrome        # optional: run in the browser
```

**Accounts:** sign up in the app, then log in with your username or email. Username log-in goes through the `username-login` Edge Function, so the app never sees other people's email addresses. Admin accounts are made in the Supabase dashboard (see *Admin accounts and dashboard*).

Do **not** run `database/03_seed.sql` on the live project: its test accounts share a password that is written in this public repository.

## Orders and custom orders (Milestone 3)

Orders and custom requests are saved in PostgreSQL through the functions in
`database/04_orders_and_custom_orders.sql`. **Run that file once in Supabase → SQL Editor**
(after 01 and 02). It adds:

- **Buy now** → `place_order`: reserves stock for 24 hours (made-to-order when out of stock);
  unpaid reservations are released by `release_expired_reservations`.
- **Payment proof** → `submit_payment`: receipt photo in the `private-files` bucket; reused reference
  numbers and receipt images (SHA-256) are rejected. The seller confirms or rejects it with `review_payment`.
- **Progress** → `set_order_status`: seller marks in production / shipped, buyer confirms receipt,
  either can cancel while unpaid. A trigger only allows valid status steps; every change is logged in
  `order_status_history`.
- **Custom request** → `submit_custom_request`; the seller answers with `send_quote` (new versions
  replace old ones) or `decline_custom_request`; the buyer uses `respond_to_quote` to accept (creates the
  order and books a weekly capacity slot) or ask for changes, or `cancel_custom_request`.
- `my_orders` and `my_custom_requests` return everything the screens show in one call each.

## Screens

| # | Screen | Route |
|---|--------|-------|
| 1 | Log in | `/login` |
| 2 | Sign up | `/signup` |
| – | Forgot password | `/forgot-password` |
| 3 | Home (Featured, Categories, Recent searches, More to explore) | `/home` |
| – | Search / category results + filter and sort sheets | `/search?q=&category=` |
| 4 | My store (profile, Sign out, listings, filter) | `/store` |
| – | Edit profile | `/store/edit` |
| – | Another maker's store (Message, Follow) | `/seller/:id` |
| 5 | Product details (gallery, Custom order, Buy now) | `/product/:id` |
| 6 | Custom order request | `/product/:id/custom` |
| 7 | Request sent (waiting for the seller) | `/request-sent/:code` |
| 8 | Chat (quote card: Confirm order / Ask for changes; seller: Send a quote) | `/chat/:id` |
| 9–10 | Messages with Buying and Selling tabs | `/messages` |
| 11 | New listing (Sell) and Edit listing | `/sell`, `/listing/:id/edit` |
| – | Checkout (Buy now: quantity, total, place order) | sheet on `/product/:id` |
| – | Orders (Buying / Selling, Custom requests shortcut) | `/orders` |
| – | Order details (timeline, payment proof upload/check, status actions, cancel, review) | `/order/:number` |
| – | Custom requests (Buying / Selling) | `/requests` |
| – | Request details (quotes, Send a quote / Decline, Accept / Ask for changes / Cancel) | `/request/:code` |
| – | Saved items | `/saved` |
| – | Notifications | `/notifications` |

**Navigation:** while signed out, only Log in, Sign up and Forgot password are reachable. After signing in, the app opens on Home with the bottom bar: **Home · Messages · Sell (+) · Orders · Saved**. Every other screen opens on top and has a back button. Signing out from My store returns to Log in.

## Project structure

```
lib/
  main.dart                     app entry, theme, router
  core/
    theme/app_colors.dart       Milestone 1 palette (olive moss = buyer, clay = seller)
    theme/app_theme.dart        Plus Jakarta Sans, spacing, radii, component themes
    router/app_router.dart      go_router: auth redirect, bottom-bar shell, all routes
    utils/format.dart           peso, date and time formatting
  data/
    models.dart                 Product, Seller, ChatThread, Order, …
    api/api_client.dart         HTTP client for the CraftHive REST API (/api/v1)
    repositories/               one file per area: auth, catalog, listing, order, custom order, chat, …
    providers.dart              Riverpod state: auth, catalog, saved, chats, orders, …
    mock_data.dart              sample data for the tests and for running without Firebase
  shared/widgets/
    craft_icon*.dart            stroke icons from the mock-ups (flutter_svg)
    common.dart                 buttons, fields, chips, status pills, avatars, empty states
    photo_picker.dart           "Take a photo / Choose from gallery" for every photo in the app
    product_widgets.dart        product cards, grid, photo placeholder, seller strip
    main_shell.dart             bottom navigation bar with the centre Sell button
  features/                     one folder per module (auth, home, product, custom_order,
                                messages, selling, store, orders, saved, notifications)
assets/
  images/logo.png               CraftHive logo
test/                         unit and widget tests
```

## Packages

`flutter_riverpod` (state), `go_router` (navigation), `supabase_flutter` (database, login, storage), `http` (CraftHive REST API), the Firebase packages (chat, notifications, presence), `image_picker`, `image` and `crypto` (receipt photos and their hashes), `share_plus` and `app_links` (sharing), `flutter_svg` and `google_fonts` (icons and Plus Jakarta Sans).

## Photos (camera and gallery)

Every place that takes a photo asks **Take a photo** or **Choose from gallery**
(`lib/shared/widgets/photo_picker.dart`): profile photo, listing photos, Verified Maker ID and
work photos, dispute evidence, chat photos, custom order reference photo and payment receipts.

- Each use has a `PhotoRequest` preset: the profile photo opens the **front camera** and is shrunk
  to 600 px; the ID photo opens the back camera with a tip about corners and glare; payment receipts
  list the gallery first (they are usually GCash or bank screenshots). Photos are shrunk to 1600 px
  and refused over 5 MB.
- The phone's own camera app takes the photo, so CraftHive needs **no CAMERA permission**. The
  manifest lists the camera intent under `<queries>` (Android 11+); `setup.ps1` / `setup.sh` add it.
- If Android closes CraftHive while the camera is open (low memory), the photo is recovered at the
  next start (`recoverLostPhoto()` in `main.dart`) and offered as **Use the photo you just took**.
- Tests swap the picker through `photoPickerProvider` (see `test/photo_picker_test.dart`).

## Search

Search lives in `lib/data/search.dart` (matching and filters) and `lib/features/home/search_screen.dart` (UI).

- **Typo-tolerant matching** (`lib/core/utils/fuzzy.dart`): every word of the query has to match the
  title, store, category, description or custom options, either exactly, as singular or plural
  ("candles"), as the start of a word ("bouq", or "boqu" with a typo while typing), inside a longer
  word, or with a few typos ("boquet", "candel", "keychian"). Words of 3 letters or fewer must match
  exactly, typos never match little words like "and", and in words of up to 5 letters the first
  letter must be right. A lone letter is ignored, so "t-shirt" finds shirts. "Best match" ranks
  title matches first.
- **Closest matches:** when no listing matches every word ("crochet keychain for my mom"), the
  listings matching the most words are shown with a note, instead of an empty screen.
- **Filters:** category, maximum price, accepts custom orders, in stock, **distance from your city**
  (10–300 km) and **delivered by** a date. "Nearest" sorting appears once a city is set; the city
  starts from the one on your profile.
- **Delivery estimate:** in stock = 1 day to pack, otherwise the listing's days to make (always for
  custom orders), plus courier days by distance (under 25 km: 1, 150 km: 2, 500 km: 3, farther or
  unknown: 5).
- **Store positions:** run `database/10_search_location.sql` once in Supabase → SQL Editor so the
  store cards include the store's coordinates (rounded to about 1 km). Without it, or for stores
  without coordinates, the centre of the store's city (`lib/core/utils/geo.dart`) is used.

## Verified Maker

Makers apply from **My store → Verified Maker**; CraftHive admins review them in the app.

- **Apply** (`lib/features/verification/verification_screen.dart`): type of government ID, a photo of
  it, 2–6 photos of their work, and consent under the Data Privacy Act of 2012. Files go to
  `private-files/{user_id}/verification/` (only the maker and admins can open them).
- **Review** (`lib/features/admin/admin_verification_screen.dart`): log in with an admin account
  (a row in the `admin` table, see *Admin accounts and dashboard*). Admins land on *Maker verification*
  (Waiting / Reviewed), open an application to see the ID and work photos, then **Approve** or
  **Not approved** with a reason the maker sees. Buyers and makers cannot open these screens.
- **Badge:** approved stores show the Verified Maker badge on the store card, product page and
  product cards.
- **ID deletion (RA 10173):** the ID photo is deleted on `seller.id_purge_date`, **30 days after the
  decision**. Replaced or removed ID and work photos, the photos of a deleted account and uploads
  that were never sent are deleted the next night. A trigger keeps the deletion queue in step with
  the seller table, so the date the maker and admins see is always the date it is deleted
  (`database/17_id_purge_automation.sql`). Each run is recorded in `private_file_purge_run`.

**Setup (once):**

1. Run `database/11_verified_maker.sql` in Supabase → SQL Editor. It adds the review functions and
   the deletion queue, and stops makers from changing their own verification status.
2. Deploy the deletion function with JWT verification off:
   `supabase functions deploy purge-private-files --no-verify-jwt`
3. Run `database/16_security_fixes.sql`. It creates the job's secret in Vault and schedules the
   deletion every day at 3:15 AM Philippine time. No function secret has to be set by hand.
4. Run `database/17_id_purge_automation.sql`, then deploy the function again (step 2). It adds the
   triggers that keep the queue in step with `seller.id_purge_date`, a repair job at 3:05 AM, and
   the run log. It also catches up at once: IDs whose date has passed go in the next run.

Steps 1–3 are done on the live project (December 2026).

## Disputes (Report a problem)

Either side of an order can report a problem once something has been paid
(Order details → **Report a problem**). A CraftHive admin reviews it.

- **Report** (`lib/features/disputes/report_problem_screen.dart`): what went wrong (a list for buyers
  and one for sellers), a description (at least 15 characters) and up to 5 photos. Photos go to
  `private-files/{user_id}/{order_id}/`, which the buyer, the seller and admins can open.
- **On the order:** the report card shows its status (Reported → Under review → Resolved / Closed),
  both sides' photos, and the admin's decision. Both sides can add photos while it is open. Each
  order has at most one open report.
- **Admin** (`lib/features/admin/admin_dispute_screen.dart`): the *Disputes* tab on the admin home lists
  open reports first. A case shows the order, accepted quote, payments with their proof, and all
  photos. The admin can **Start review**, **Resolve** or **Close without action**, writing a decision
  both sides see. The database saves the decision, its date and the admin who made it.
- **Notifications:** through `firebase-bridge`. The other side hears about a new report, and both
  sides hear when it is under review and when it is decided (also posted in their chat).

**Setup:** run `database/12_disputes.sql` in Supabase, then redeploy the bridge:
`supabase functions deploy firebase-bridge`.

## Admin accounts and dashboard

CraftHive staff sign in with the same Log in screen. Staff accounts live in the `admin` table, outside the marketplace `users` table, so they only see the admin screens.

- **Overview** (`lib/features/admin/admin_dashboard.dart`) shows:
  - makers waiting, with the oldest date
  - open disputes (new and under review)
  - decisions made this week
  - verified makers out of all stores
  - your own decisions
  - the ID-photo status (on file, being deleted this week, deleted in the last 30 days)

  It shows a red warning if any ID photo is past its 30-day deletion date, which means the daily purge job isn't running. Tap a card to jump to its tab.
- **Makers / Reviewed / Disputes** are the review queues from the Verified Maker and Disputes sections.
- **Staff** has two roles:
  - *Moderators* review makers and disputes.
  - *Superadmins* can also add staff (by work email; the person gets an email to choose their own password), change roles, and deactivate or reactivate staff.

  Deactivating blocks the sign-in but keeps the record, so the name stays on past decisions. CraftHive always keeps at least one active superadmin. A marketplace account's email can't be made a staff account.

**Setup:** run `database/13_admin_dashboard.sql`, then deploy the function:
`supabase functions deploy admin-accounts`. Add `ph.crafthive.app://reset-password` to
Authentication → URL Configuration → Redirect URLs, the same link that Forgot password uses.
To make the first superadmin: Authentication → Users → **Add user** (email, password, Auto Confirm), then in the SQL editor:

```sql
insert into public.admin (auth_uid, first_name, last_name, email, role)
select id, 'First', 'Last', lower(email), 'superadmin' from auth.users where lower(email) = 'staff@example.com';
```

Staff log in with their **email**.

## Reports (Milestone II, Information Needs)

Admins: **Reports** tab on the admin home, with all seven reports. Sellers: **My store → Store reports**, with the four reports about their own store (marked "store" below). Each report can be copied as CSV to paste into a spreadsheet.

| # | Report | Who | Built by |
|---|---|---|---|
| 1 | Store Directory | admins | `report_store_directory()` |
| 2 | Product Listing (by store / category) | admins, store | `report_product_listing()` |
| 3 | Search and Browse (term, filters, ready-by, trust score, distance) | admins | the app's own search + `store_trust_scores()` |
| 4 | Custom Request and Quote (quote versions in order) | admins, store | `report_custom_requests()` |
| 5 | Order and Payment (items and payments under each order) | admins, store | `report_orders()` |
| 6 | Seller Reliability (with trust score) | admins, store | `report_seller_reliability()` |
| 7 | Marketplace Activity (per category) | admins | `report_marketplace_activity()` |

**Seller trust score (0–100)** is made of:
- 30% on-time completion
- 25% average rating
- 20% completed orders vs cancelled orders
- 15% orders without disputes
- 10% Verified Maker

A part with no data yet counts as 0.7, so new stores start in the middle. The Search and Browse report uses the last 180 days. Period reports default to 90 days, and you can pick 30 days, 90 days, this year, or all time.

**Setup:** run `database/14_reports.sql` in Supabase.

## Sharing items and stores

The share buttons on an item page, on a store page, and **Share store** on My store open the phone's share sheet (`share_plus`) with a short message and a link that opens the app:

- `ph.crafthive.app://open/product/{product_id}`
- `ph.crafthive.app://open/store/{store_id}`

The message also gives the item name, price, store and city, so it is still useful in chat apps that don't make the link tappable. A link opened while signed out opens right after login. A link to your own store opens My store (`lib/shared/sharing.dart`, `lib/core/utils/share_links.dart`).

**Setup:** run `setup.ps1` (or `setup.sh`) again. It adds the `ph.crafthive.app://open` link to the Android manifest if it isn't there yet. Tappable web links (https) would need a CraftHive website domain with Android App Links; that isn't set up yet.
