# Booking Platform (GitHub Pages + Supabase)

Static website (HTML/CSS/JS, PWA, Arabic / French / English) hosted on **GitHub Pages**,
with **Supabase** as the database and admin login. No server to run.

## 1. Supabase (5 minutes)
1. Create a project at https://supabase.com.
2. **SQL Editor** → paste all of `supabase/schema.sql` → **Run**.
3. **Authentication → Users → Add user**: create your admin account (e-mail + password).
   Then **Authentication → Sign In / Providers**: turn **off** "Allow new users to sign up".
4. **SQL Editor** → run (with your e-mail):
   ```sql
   insert into public.admins (user_id)
   select id from auth.users where email = 'you@example.com' on conflict do nothing;
   ```
5. **Project Settings → API**: copy the *Project URL* and the *anon / publishable* key.
6. Open `config.js` and paste them in. (The anon key is public by design; the data is protected by the
   Row Level Security rules in `schema.sql`. Never use the `service_role` key.)



## 3 Customising
- Business name, services, hours, days off: **Admin tab** after signing in.
- Business time zone: change `"tz"` in `get_config()` inside `schema.sql` (default `Africa/Algiers`).
- Texts / new language: `locales/*.json`, then add the code to `LOCALES` in `app.js` and the file to `sw.js`.

## Security notes
- Visitors can only: read free hours, create a booking, cancel with their own booking code.
- Names and phone numbers are readable only by accounts listed in `public.admins`.
- If you edit files later and the old version still shows, bump `CACHE` in `sw.js`.
