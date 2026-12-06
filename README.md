# ToolRequest
Created by Lee Romero

Request tools without verbal requests. Nothing gets lost.

**Tools only.** No maintenance - maintenance already exists at work.

Live demo: https://toolrequest-eight.vercel.app

**Lighthouse (mobile):** Performance 97 · Accessibility 100 · Best Practices 100 · SEO 100

![Lighthouse mobile scores: Performance 97, Accessibility 100, Best Practices 100, SEO 100](docs/lighthouse.png)

## What it solves

Sometimes requests can get lost or delayed, which can slow down work. ToolRequest helps keep everything organized in one place, so nothing is missed and work flows smoothly.

ToolRequest puts every request in one place, with status.

Why this is good for supervisors:
Supervisors today have to do too much multitasking. When one person has to do everything in their head, there is a high risk that something gets overlooked.
ToolRequest removes that multitasking. Every request is in one place. Nothing falls through the cracks.
This improves workflow, less chasing, less work stoppage.
And it improves morale: workers feel heard because their request is written and visible. When workers feel heard, they work better, and work comes out with the best possible quality.

## What's new in Pilot v2

- **Real database.** Requests are saved in a cloud database (Supabase / Postgres). Nothing disappears when the page reloads.
- **Live updates.** The supervisor sees new requests the second they are created, on any phone or computer, without refreshing.
- **Urgent alerts.** A new request shows a banner and plays a sound. URGENT - WORK STOPPED plays three beeps and goes to the top of the list in red.
- **Phone notifications.** Supervisors get a push notification for every new request, even with the page closed and the phone locked - on iPhone (added to the Home Screen) and Android. Urgent requests arrive marked with 🚨, in each supervisor's language.
- **Installable.** ToolRequest can be added to the Home Screen and opens like an app, with its own icon.
- **Reminders.** While an URGENT - WORK STOPPED request is still Pending, the alarm rings again every 10 minutes until the supervisor acts on it.
- **QR code per station.** Workers don't need an account or a password. They scan the QR code stuck at their station and ToolRequest opens ready to use.
- **Supervisor sign in.** Only the supervisor signs in with email and password.
- **Workers see their status.** "My station's requests" shows Pending / Approved / Delivered and updates by itself.
- **Printable QR codes.** The supervisor can add stations and print all QR codes from the dashboard.
- **Departments managed by the supervisor.** Add new departments and change budgets from the dashboard - no code changes needed.

## How it works

### WORKER - Easy for everyone
1. Scans the QR code at their station (once - the phone remembers it)
2. Writes who is requesting, what tool, for what job
3. Chooses supplier: MSC, Amazon, Grainger - all three same size
4. Can search directly in MSC, Amazon, or Grainger from inside ToolRequest
5. Easy option: just copy the MSC# - only numbers, e.g. 09255092. No need to copy a long link. ToolRequest builds the link automatically and selects MSC by itself.
6. Link is optional. Full links, links without https://, and text shared from the Amazon app all work.
7. Worker does NOT set cost. Supervisor sets cost.
8. Chooses urgency: Normal / Urgent / URGENT - WORK STOPPED
9. Taps Create Request and sees the status update live

### SUPERVISOR
1. Signs in with email and password
2. Sees all requests live in one dashboard, with sound alerts
3. Sees totals: Total / Urgent / Delivered
4. Sees department budgets: Welding, Machining, Assembly, Maintenance
5. Sets the cost for each request. Worker never sets cost.
6. Opens the store link with one tap - MSC, Amazon, Grainger
7. Taps Approve / Delivered / Pending to update status
8. Adds stations and prints their QR codes
9. Adds departments and changes budgets
10. Turns on phone notifications for their own phone (one tap)

## Security - the rules live in the database
The page is public, so the rules are enforced by the database itself with Row Level Security (RLS), not only by the screen:
- Without a valid station QR code, nobody can create requests.
- Workers can only create requests and see their own station's status. They can never set cost, approve, or see other stations.
- Only signed-in supervisors can read all requests and change status and cost. Nobody can delete requests from the page.
- Public sign-ups are turned off. Supervisor accounts are created by hand.
- Anti-abuse limit: max 20 requests per station every 10 minutes.
- Notifications are sent by the database, not by the page: a trigger calls a Supabase Edge Function protected by a secret stored in Supabase Vault. Phone subscriptions can't be read from the page, and a failed notification never blocks a worker's request.

## Suppliers
- MSC - mscdirect.com - Main industrial supplier. Easy MSC# lookup.
- Amazon - Good for small items and consumables.
- Grainger - Another major industrial supplier, same level as MSC.

## Languages
English | Español | Kreyòl | Français
Every screen is translated, and each person sees the app in the language they choose. Text a worker types (like notes) stays as they wrote it.

## Tech
- Front end: one file, `index.html` (HTML, CSS, JavaScript - no framework)
- Database, sign in and live updates: Supabase (Postgres + Row Level Security + Realtime)
- Database setup: `supabase/schema.sql`, then `supabase/02_departments.sql`, then `supabase/03_push.sql`
- QR codes: qrcode-generator
- Push notifications: Web Push (VAPID) with a service worker (`sw.js`) and a web app manifest; sent by a Supabase Edge Function (`supabase/functions/notify-supervisors`, Deno + @pushforge/builder) called from a database trigger (pg_net)
- Hosted on Vercel (free Hobby), code stored on GitHub

## Run your own copy
1. Create a free Supabase project.
2. In SQL Editor, run `supabase/schema.sql`, then `supabase/02_departments.sql`, then `supabase/03_push.sql` (once each, in that order).
3. In Authentication > Users, create the supervisor user, then run:
   `insert into public.supervisors (user_id) select id from auth.users where email = 'you@example.com';`
4. In Authentication > Sign In / Providers, turn off "Allow new users to sign up".
5. In `index.html`, change `SUPABASE_URL` and `SUPABASE_KEY` to your project's URL and publishable key. Never use the secret key in the page.
6. Push notifications (optional):
   - Generate a VAPID key pair. Put the public key in `index.html` (`VAPID_PUBLIC`).
   - In Edge Functions > Secrets add `VAPID_PRIVATE_KEY` (private key as JWK), `VAPID_SUBJECT` (`mailto:you@example.com`) and `WEBHOOK_SECRET` (a long random string).
   - In SQL Editor run: `select vault.create_secret('SAME_WEBHOOK_SECRET', 'push_webhook_secret');`
   - Deploy `supabase/functions/notify-supervisors/index.ts` as a function named `notify-supervisors`, and turn off "Verify JWT" (the function checks `WEBHOOK_SECRET` itself).
   - Change the function URL in `supabase/03_push.sql` to your project's URL.
7. Deploy to Vercel (or any static host).

## Roadmap
- [x] Lighthouse audit - 97 / 100 / 100 / 100 (mobile)
- [ ] Host on AWS (S3 + CloudFront + GitHub Actions)

Built by Lee Romero - Pilot v2
