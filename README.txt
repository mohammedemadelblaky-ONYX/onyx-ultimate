ONYX — Ultimate Business OS
===========================

A premium business dashboard UI plus a Supabase multi-tenant backend foundation.

INCLUDED
- Responsive dark dashboard UI and client-side demo interactions.
- Supabase/Postgres schema for profiles, workspaces, membership roles, clients, projects, tasks, invoices and calendar events.
- Row Level Security policies for workspace isolation and basic role-based access.
- Atomic create_workspace() function and Arabic setup guide at docs/SAAS_SETUP_AR.md.

IMPORTANT STATUS
This package is NOT yet a complete production SaaS. The current dashboard UI is still a front-end demo and is NOT wired to the Supabase schema. Auth screens, CRUD integration, invitations, billing, storage, audit logging, automated tests, monitoring and security review remain to be implemented. Never claim otherwise when presenting or selling it.

START
1. Open index.html to preview the UI.
2. Read docs/SAAS_SETUP_AR.md.
3. On a new Supabase project, run supabase/migrations/001_initial_schema.sql in SQL Editor.
4. Complete the remaining integration and security checklist before production use.

SECURITY
Never expose a Supabase service_role key in browser code. Use only the publishable/anon key client-side, with RLS enabled. Do not commit secrets.
