-- Medicora production foundation
-- Apply only to a NEW Supabase project after reviewing the schema.
create extension if not exists pgcrypto;

create type public.account_role as enum ('patient','doctor');
create type public.appointment_status as enum ('requested','confirmed','cancelled','completed','rejected');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 2 and 100),
  role public.account_role not null default 'patient',
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.doctor_profiles (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  public_name text not null,
  specialty text not null,
  license_number text,
  years_experience smallint not null default 0 check (years_experience between 0 and 80),
  consultation_fee integer not null default 0 check (consultation_fee >= 0),
  focus_areas text[] not null default '{}',
  bio text,
  is_verified boolean not null default false,
  is_accepting_patients boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.doctor_patient_links (
  id uuid primary key default gen_random_uuid(),
  doctor_id uuid not null references public.profiles(id) on delete restrict,
  patient_id uuid not null references public.profiles(id) on delete restrict,
  status text not null default 'active' check (status in ('active','ended','pending')),
  created_at timestamptz not null default now(),
  unique(doctor_id,patient_id),
  check (doctor_id <> patient_id)
);

create table public.appointments (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references public.profiles(id) on delete restrict,
  doctor_id uuid not null references public.profiles(id) on delete restrict,
  starts_at timestamptz not null,
  duration_minutes smallint not null default 60 check (duration_minutes between 15 and 240),
  consultation_mode text not null check (consultation_mode in ('video','chat','in_person')),
  topic text,
  status public.appointment_status not null default 'requested',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.mood_entries (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references public.profiles(id) on delete cascade,
  mood smallint not null check (mood between 1 and 5),
  tags text[] not null default '{}',
  note text,
  entry_date date not null default current_date,
  created_at timestamptz not null default now()
);

create table public.journal_entries (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references public.profiles(id) on delete cascade,
  title text,
  body text not null check (char_length(body) <= 12000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.screening_results (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references public.profiles(id) on delete cascade,
  instrument text not null check (instrument in ('PHQ-9','GAD-7')),
  answers smallint[] not null,
  score smallint not null,
  completed_at timestamptz not null default now(),
  constraint screening_score_range check (
    (instrument='PHQ-9' and score between 0 and 27 and cardinality(answers)=9)
    or (instrument='GAD-7' and score between 0 and 21 and cardinality(answers)=7)
  )
);

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  appointment_id uuid references public.appointments(id) on delete set null,
  sender_id uuid not null references public.profiles(id) on delete restrict,
  recipient_id uuid not null references public.profiles(id) on delete restrict,
  body text not null check (char_length(body) between 1 and 5000),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  check(sender_id <> recipient_id)
);

create table public.clinical_notes (
  id uuid primary key default gen_random_uuid(),
  doctor_id uuid not null references public.profiles(id) on delete restrict,
  patient_id uuid not null references public.profiles(id) on delete restrict,
  appointment_id uuid references public.appointments(id) on delete set null,
  note_type text not null default 'session',
  subjective text,
  objective text,
  assessment text,
  plan text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.doctor_availability (
  id uuid primary key default gen_random_uuid(),
  doctor_id uuid not null references public.profiles(id) on delete cascade,
  weekday smallint not null check (weekday between 0 and 6),
  start_time time not null,
  end_time time not null,
  is_active boolean not null default true,
  check(start_time < end_time)
);

create table public.audit_events (
  id bigint generated always as identity primary key,
  actor_id uuid references public.profiles(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  created_at timestamptz not null default now()
);

create index idx_mood_patient_date on public.mood_entries(patient_id,entry_date desc);
create index idx_journal_patient_created on public.journal_entries(patient_id,created_at desc);
create index idx_screening_patient_completed on public.screening_results(patient_id,completed_at desc);
create index idx_appointments_patient_start on public.appointments(patient_id,starts_at desc);
create index idx_appointments_doctor_start on public.appointments(doctor_id,starts_at desc);
create index idx_messages_recipient_created on public.messages(recipient_id,created_at desc);
create index idx_notes_patient_created on public.clinical_notes(patient_id,created_at desc);

create or replace function public.current_role()
returns public.account_role language sql stable security definer
set search_path = public, pg_temp
as $$ select role from public.profiles where id = auth.uid() $$;

create or replace function public.is_linked_patient(p_patient uuid)
returns boolean language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.doctor_patient_links l
    where l.doctor_id=auth.uid() and l.patient_id=p_patient and l.status='active'
  )
$$;

create or replace function public.is_linked_doctor(p_doctor uuid)
returns boolean language sql stable security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.doctor_patient_links l
    where l.patient_id=auth.uid() and l.doctor_id=p_doctor and l.status='active'
  )
$$;

-- Create a profile automatically for each newly registered Auth user.
-- Never trust raw_user_meta_data for role; only admin-controlled raw_app_meta_data may assign 'doctor'.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
  assigned_role public.account_role := case
    when new.raw_app_meta_data->>'role' = 'doctor' then 'doctor'::public.account_role
    else 'patient'::public.account_role
  end;
begin
  insert into public.profiles(id,display_name,role)
  values(new.id,coalesce(nullif(new.raw_user_meta_data->>'display_name',''),split_part(new.email,'@',1)),assigned_role);
  return new;
end;
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- RLS on every exposed table.
alter table public.profiles enable row level security;
alter table public.doctor_profiles enable row level security;
alter table public.doctor_patient_links enable row level security;
alter table public.appointments enable row level security;
alter table public.mood_entries enable row level security;
alter table public.journal_entries enable row level security;
alter table public.screening_results enable row level security;
alter table public.messages enable row level security;
alter table public.clinical_notes enable row level security;
alter table public.doctor_availability enable row level security;
alter table public.audit_events enable row level security;

-- Remove broad default grants; explicitly grant the minimum client operations.
revoke all on public.profiles, public.doctor_profiles, public.doctor_patient_links,
 public.appointments, public.mood_entries, public.journal_entries,
 public.screening_results, public.messages, public.clinical_notes,
 public.doctor_availability, public.audit_events from anon, authenticated;

grant select on public.profiles to authenticated;
grant update(display_name,avatar_url) on public.profiles to authenticated;
grant select(user_id,public_name,specialty,years_experience,consultation_fee,focus_areas,bio,is_verified,is_accepting_patients) on public.doctor_profiles to authenticated;
grant update(specialty,years_experience,consultation_fee,focus_areas,bio,is_accepting_patients)
 on public.doctor_profiles to authenticated;
grant select on public.doctor_patient_links to authenticated;
grant select,insert on public.appointments to authenticated;
grant update(status) on public.appointments to authenticated;
grant select,insert,update,delete on public.mood_entries to authenticated;
grant select,insert,update,delete on public.journal_entries to authenticated;
grant select,insert on public.screening_results to authenticated;
grant select,insert on public.messages to authenticated;
grant update(read_at) on public.messages to authenticated;
grant select,insert,update on public.clinical_notes to authenticated;
grant select,insert,update,delete on public.doctor_availability to authenticated;

create policy profiles_read_self on public.profiles for select to authenticated using(id=auth.uid());
create policy profiles_update_self on public.profiles for update to authenticated
 using(id=auth.uid()) with check(id=auth.uid());
create policy profiles_read_linked_patient on public.profiles for select to authenticated
 using(public.current_role()='doctor' and exists(
   select 1 from public.doctor_patient_links l
   where l.doctor_id=auth.uid() and l.patient_id=id and l.status='active'
 ));

create policy doctor_directory_read_verified on public.doctor_profiles for select to authenticated
 using(is_verified=true and exists(select 1 from public.profiles p where p.id=user_id and p.role='doctor'));
create policy doctor_read_own_profile on public.doctor_profiles for select to authenticated
 using(user_id=auth.uid());
create policy doctor_update_own_profile on public.doctor_profiles for update to authenticated
 using(user_id=auth.uid() and public.current_role()='doctor')
 with check(user_id=auth.uid() and public.current_role()='doctor');

create policy links_read_participants on public.doctor_patient_links for select to authenticated
 using(doctor_id=auth.uid() or patient_id=auth.uid());

create policy appointments_read_participants on public.appointments for select to authenticated
 using(patient_id=auth.uid() or doctor_id=auth.uid());
create policy appointments_patient_create on public.appointments for insert to authenticated
 with check(patient_id=auth.uid() and public.current_role()='patient'
   and exists(select 1 from public.doctor_profiles d where d.user_id=doctor_id and d.is_verified=true and d.is_accepting_patients=true));
create policy appointments_doctor_update on public.appointments for update to authenticated
 using(doctor_id=auth.uid() and public.current_role()='doctor' and public.is_linked_patient(patient_id))
 with check(doctor_id=auth.uid() and public.current_role()='doctor' and public.is_linked_patient(patient_id));

create policy mood_patient_all on public.mood_entries for all to authenticated
 using(patient_id=auth.uid() and public.current_role()='patient')
 with check(patient_id=auth.uid() and public.current_role()='patient');
create policy mood_linked_doctor_read on public.mood_entries for select to authenticated
 using(public.current_role()='doctor' and public.is_linked_patient(patient_id));

create policy journal_patient_all on public.journal_entries for all to authenticated
 using(patient_id=auth.uid() and public.current_role()='patient')
 with check(patient_id=auth.uid() and public.current_role()='patient');
create policy journal_linked_doctor_read on public.journal_entries for select to authenticated
 using(public.current_role()='doctor' and public.is_linked_patient(patient_id));

create policy screening_patient_read on public.screening_results for select to authenticated
 using(patient_id=auth.uid());
create policy screening_patient_insert on public.screening_results for insert to authenticated
 with check(patient_id=auth.uid() and public.current_role()='patient');
create policy screening_linked_doctor_read on public.screening_results for select to authenticated
 using(public.current_role()='doctor' and public.is_linked_patient(patient_id));

create policy messages_participants_read on public.messages for select to authenticated
 using(sender_id=auth.uid() or recipient_id=auth.uid());
create policy messages_sender_insert on public.messages for insert to authenticated
 with check(sender_id=auth.uid() and (
   public.is_linked_doctor(recipient_id) or public.is_linked_patient(recipient_id)
 ));
create policy messages_recipient_update on public.messages for update to authenticated
 using(recipient_id=auth.uid()) with check(recipient_id=auth.uid());

create policy notes_doctor_manage on public.clinical_notes for all to authenticated
 using(doctor_id=auth.uid() and public.current_role()='doctor' and public.is_linked_patient(patient_id))
 with check(doctor_id=auth.uid() and public.current_role()='doctor' and public.is_linked_patient(patient_id));

create policy availability_read on public.doctor_availability for select to authenticated using(true);
create policy availability_doctor_manage on public.doctor_availability for all to authenticated
 using(doctor_id=auth.uid() and public.current_role()='doctor')
 with check(doctor_id=auth.uid() and public.current_role()='doctor');

-- Audit table intentionally has no browser grants. Write audit events from trusted server-side code only.
