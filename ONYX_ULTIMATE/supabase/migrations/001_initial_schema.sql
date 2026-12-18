-- ONYX Business OS — Supabase foundation
-- Run in a new Supabase project's SQL Editor. Review before production use.
create extension if not exists pgcrypto;

create type public.member_role as enum ('owner','admin','member','viewer');
create type public.work_status as enum ('planned','active','on_hold','completed','cancelled');
create type public.task_status as enum ('todo','in_progress','blocked','done');
create type public.task_priority as enum ('low','medium','high','urgent');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 80),
  slug text not null unique check (slug ~ '^[a-z0-9-]{3,48}$'),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.workspace_members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.member_role not null default 'member',
  joined_at timestamptz not null default now(),
  primary key (workspace_id,user_id)
);
create table public.clients (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  name text not null,
  email text,
  phone text,
  company text,
  notes text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.projects (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  client_id uuid references public.clients(id) on delete set null,
  name text not null,
  description text,
  status public.work_status not null default 'planned',
  progress smallint not null default 0 check (progress between 0 and 100),
  start_date date,
  due_date date,
  budget numeric(12,2) check (budget is null or budget >= 0),
  currency char(3) not null default 'USD',
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  project_id uuid references public.projects(id) on delete set null,
  title text not null,
  details text,
  status public.task_status not null default 'todo',
  priority public.task_priority not null default 'medium',
  due_at timestamptz,
  assigned_to uuid references auth.users(id) on delete set null,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  client_id uuid references public.clients(id) on delete set null,
  invoice_number text not null,
  amount numeric(12,2) not null check (amount >= 0),
  currency char(3) not null default 'USD',
  status text not null default 'draft' check (status in ('draft','sent','paid','overdue','void')),
  issued_on date,
  due_on date,
  notes text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(workspace_id,invoice_number)
);
create table public.calendar_events (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  title text not null,
  description text,
  starts_at timestamptz not null,
  ends_at timestamptz,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at is null or ends_at >= starts_at)
);

create index on public.workspace_members(user_id,workspace_id);
create index on public.clients(workspace_id,created_at desc);
create index on public.projects(workspace_id,status);
create index on public.tasks(workspace_id,status,due_at);
create index on public.invoices(workspace_id,status,due_on);
create index on public.calendar_events(workspace_id,starts_at);

create or replace function public.is_workspace_member(target uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from public.workspace_members m where m.workspace_id=target and m.user_id=auth.uid()) $$;
create or replace function public.has_workspace_role(target uuid, allowed public.member_role[])
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from public.workspace_members m where m.workspace_id=target and m.user_id=auth.uid() and m.role=any(allowed)) $$;
revoke all on function public.is_workspace_member(uuid) from public;
revoke all on function public.has_workspace_role(uuid,public.member_role[]) from public;
grant execute on function public.is_workspace_member(uuid) to authenticated;
grant execute on function public.has_workspace_role(uuid,public.member_role[]) to authenticated;

-- Create profile on signup.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path=public
as $$ begin
 insert into public.profiles(id,display_name) values(new.id,coalesce(new.raw_user_meta_data->>'display_name','')) on conflict(id) do nothing;
 return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

-- Workspace creation must happen through this function so the creator becomes owner atomically.
create or replace function public.create_workspace(workspace_name text, workspace_slug text)
returns uuid language plpgsql security definer set search_path=public
as $$ declare new_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 insert into public.workspaces(name,slug,created_by) values(workspace_name,lower(workspace_slug),auth.uid()) returning id into new_id;
 insert into public.workspace_members(workspace_id,user_id,role) values(new_id,auth.uid(),'owner');
 return new_id;
end $$;
grant execute on function public.create_workspace(text,text) to authenticated;

-- Updated timestamps.
create or replace function public.set_updated_at() returns trigger language plpgsql
as $$ begin new.updated_at=now(); return new; end $$;
do $$ declare t text; begin
 foreach t in array array['profiles','workspaces','clients','projects','tasks','invoices','calendar_events'] loop
  execute format('drop trigger if exists set_updated_at on public.%I',t);
  execute format('create trigger set_updated_at before update on public.%I for each row execute function public.set_updated_at()',t);
 end loop;
end $$;

alter table public.profiles enable row level security;
alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;
alter table public.clients enable row level security;
alter table public.projects enable row level security;
alter table public.tasks enable row level security;
alter table public.invoices enable row level security;
alter table public.calendar_events enable row level security;

create policy "profile read self" on public.profiles for select to authenticated using(id=auth.uid());
create policy "profile update self" on public.profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());
create policy "members read own workspaces" on public.workspace_members for select to authenticated using(user_id=auth.uid() or public.is_workspace_member(workspace_id));
create policy "workspace members read" on public.workspaces for select to authenticated using(public.is_workspace_member(id));
create policy "workspace admins update" on public.workspaces for update to authenticated using(public.has_workspace_role(id,array['owner','admin']::public.member_role[])) with check(public.has_workspace_role(id,array['owner','admin']::public.member_role[]));

-- Workspace data: members can read; owner/admin/member can write; viewers are read-only.
do $$ declare t text; begin
 foreach t in array array['clients','projects','tasks','invoices','calendar_events'] loop
  execute format('create policy %I on public.%I for select to authenticated using(public.is_workspace_member(workspace_id))',t||'_read_members',t);
  execute format('create policy %I on public.%I for insert to authenticated with check(public.has_workspace_role(workspace_id,array[''owner'',''admin'',''member'']::public.member_role[]))',t||'_insert_writers',t);
  execute format('create policy %I on public.%I for update to authenticated using(public.has_workspace_role(workspace_id,array[''owner'',''admin'',''member'']::public.member_role[])) with check(public.has_workspace_role(workspace_id,array[''owner'',''admin'',''member'']::public.member_role[]))',t||'_update_writers',t);
  execute format('create policy %I on public.%I for delete to authenticated using(public.has_workspace_role(workspace_id,array[''owner'',''admin'']::public.member_role[]))',t||'_delete_admins',t);
 end loop;
end $$;

-- NOTE: Membership invites/role changes, billing, audit logs, file storage, and email are intentionally
-- not exposed by client-side policies. Add server-side Edge Functions and tests before production.
