# Medicora — Production Foundation (Netlify + Supabase)

The static publish directory is `public/`; the Netlify Functions source remains outside it in `netlify/functions/`.

This package is the first secure production foundation for the supplied Medicora prototype. It is **not yet approved for real clinical/patient use**.

## What is included

- Existing Medicora UI preserved as `public/index.html`.
- Demo login credentials removed; login now uses Supabase Auth.
- Patient self-registration (doctor accounts are not self-assignable).
- Supabase schema for profiles, verified doctor profiles, doctor-patient links, appointments, mood, journal, screening, messages, clinical notes, availability and audit events.
- Row Level Security policies and explicit grants.
- Netlify Function `/api/kora`, which verifies the Supabase JWT and patient role server-side before calling the configured AI provider.
- AI API keys stay in Netlify Function environment variables, not in browser code.
- Security response headers and deployment configuration.

## Important status

This is a production-oriented foundation, not a complete clinical system. The current HTML still contains UI-only/demo behavior in several areas (for example: booking/payment flow, clinician notes, patient messaging, directory records, and doctor dashboard aggregates). Those screens must be connected to the database and tested end-to-end before real users are invited. No real patient records are included.

The application intentionally does not create doctor accounts from public registration. A verified administrator must provision the doctor profile and license verification outside the public signup flow.

## Recommended architecture

- Frontend + serverless endpoints: Netlify
- Authentication + PostgreSQL + RLS: Supabase
- Kora AI: configured AI provider called only from a Netlify Function

Supabase project region, data residency, contractual terms, backups, retention, access logging, consent, and applicable Indonesian health/privacy requirements must be reviewed before production.

## Local preview

Requires Node.js 20+ and Netlify CLI.

```bash
npm install
npm run dev
```

Create `.env` from `.env.example` and fill the values before running the local Netlify dev server.

## 1. Create Supabase project

1. Create a new project in the Supabase Dashboard.
2. Choose the project region only after checking data residency, service terms and your organization's requirements.
3. Open **SQL Editor**.
4. Review and run `supabase/migrations/20261208000100_medicora_core.sql` on the empty project.
5. In **Project Settings → API**, copy the project URL and the publishable/anon key.
6. In **Authentication → URL Configuration**, set the Site URL to your eventual Netlify URL and add the local development URL to Redirect URLs.
7. Keep email verification enabled. Configure SMTP before public launch.
8. Do not expose the `service_role` key in the frontend or commit it to Git.

## 2. Configure Netlify environment variables

In Netlify: **Site configuration → Environment variables**. Set the Functions runtime scope for:

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `KORA_API_KEY`
- `KORA_MODEL`
- `KORA_CHAT_COMPLETIONS_URL` (optional; defaults to OpenAI-compatible chat completions endpoint)

Set the values through the Netlify UI, not in `netlify.toml`. Trigger a new deploy after changing environment variables.

## 3. Deploy to Netlify

1. Create a private GitHub repository for Medicora.
2. Upload/commit this folder's contents to the repository.
3. In Netlify, choose **Add new project → Import an existing project** and connect that repository.
4. Build command: leave blank.
5. Publish directory: `public`.
6. Functions directory: `netlify/functions` (also defined in `netlify.toml`).
7. Deploy.
8. Check `/.netlify/functions/public-config` returns configuration status (do not share the returned public key unnecessarily).
9. Check `/api/kora` rejects unauthenticated requests with HTTP 401.

## 4. Provision doctor accounts safely

1. Invite/create the user through Supabase Auth using an administrator-controlled process.
2. Confirm identity, professional registration/license and authorization outside this prototype.
3. Using a trusted administrator SQL session, set `profiles.role='doctor'`.
4. Insert `doctor_profiles` with `is_verified=false` until verification is complete.
5. After verification, set `is_verified=true` and `is_accepting_patients=true` only when approved.
6. Create doctor-patient links only after a valid care relationship and consent are established.

Do not let a browser user update their own role. The migration deliberately does not grant update permission for `profiles.role` or `doctor_profiles.is_verified`.

## 5. Pre-launch checklist (mandatory)

- [ ] Review SQL policies with an independent security reviewer; test cross-account access (patient A cannot read patient B; unrelated doctor cannot read a patient).
- [ ] Add rate limiting/abuse protection to Kora and auth endpoints.
- [ ] Add consent records, privacy notice, retention/deletion/export workflows, breach response and audit-event writing.
- [ ] Add secure server-side CRUD for appointments, messages, notes, screening and mood; remove all UI-only success toasts.
- [ ] Add appointment conflict prevention, payment provider integration (if payment is required), notifications and cancellation/refund rules.
- [ ] Configure production SMTP, MFA for clinicians/admins, password reset, session expiry and account recovery.
- [ ] Configure database backups, restore drills, monitoring, error reporting and incident response.
- [ ] Review AI provider data processing, retention, region, contractual terms and safety escalation. Do not send identifiable patient details unless specifically approved.
- [ ] Clinical validation of PHQ-9/GAD-7 language, scoring, escalation, clinician workflow and accessibility.
- [ ] Verify current Indonesian privacy, health-sector, electronic-system and professional-practice obligations with qualified counsel/compliance personnel.
- [ ] Run end-to-end tests in staging with synthetic data only.

## Data safety warning

Do not enter real patient health information, screening answers, diagnoses, clinical notes, phone numbers, or identity data until the unfinished workflows and legal/security controls are completed and independently reviewed.
