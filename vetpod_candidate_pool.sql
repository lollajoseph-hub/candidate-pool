-- ============================================================================
-- VetPod — Candidate Pool expansion (roles, skills, recruiter notes & tags)
-- ADDITIVE migration. Run AFTER vetpod_schema.sql and BEFORE vetpod_match_function.sql.
-- Preserves all existing tables, RLS, triggers, matching, audit, notifications.
-- Domain: remote veterinary support professionals (CSR, scheduling, etc.).
-- NO salary matching / interview scheduling / placement feedback / travel.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. New enums for candidate professional info + skill proficiency
-- ---------------------------------------------------------------------------
do $$ begin
  if not exists (select 1 from pg_type where typname = 'shift_preference') then
    create type public.shift_preference as enum ('day','evening','overnight','flexible');
  end if;
  if not exists (select 1 from pg_type where typname = 'employment_status') then
    create type public.employment_status as enum
      ('employed','unemployed','self_employed','student','open_to_work');
  end if;
  if not exists (select 1 from pg_type where typname = 'proficiency_level') then
    create type public.proficiency_level as enum ('beginner','intermediate','advanced','expert');
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Expand candidates with structured professional fields (all filterable)
--    NOTE: primary_role is modeled by candidate_roles.is_primary (Section 2 of
--    the request), so it is intentionally NOT duplicated as a text column here.
-- ---------------------------------------------------------------------------
alter table public.candidates
  add column if not exists years_customer_service_experience integer check (years_customer_service_experience >= 0),
  add column if not exists years_veterinary_experience       integer check (years_veterinary_experience >= 0),
  add column if not exists timezone                          text,
  add column if not exists country                           text,
  add column if not exists weekly_hours_available            integer check (weekly_hours_available between 0 and 168),
  add column if not exists preferred_shift                   public.shift_preference,
  add column if not exists earliest_start_date               date,
  add column if not exists employment_status                 public.employment_status;

create index if not exists idx_candidates_country           on public.candidates (country);
create index if not exists idx_candidates_timezone          on public.candidates (timezone);
create index if not exists idx_candidates_employment_status on public.candidates (employment_status);
create index if not exists idx_candidates_preferred_shift   on public.candidates (preferred_shift);
create index if not exists idx_candidates_weekly_hours      on public.candidates (weekly_hours_available);
create index if not exists idx_candidates_earliest_start    on public.candidates (earliest_start_date);

-- ---------------------------------------------------------------------------
-- 3. ROLES (lookup) + CANDIDATE_ROLES (normalized, multi-role)
-- ---------------------------------------------------------------------------
create table if not exists public.roles (
  id          uuid primary key default gen_random_uuid(),
  name        text not null unique,
  description text,
  created_at  timestamptz not null default now()
);

create table if not exists public.candidate_roles (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id) on delete cascade,
  role_id      uuid not null references public.roles (id)      on delete cascade,
  is_primary   boolean not null default false,
  created_at   timestamptz not null default now(),
  unique (candidate_id, role_id)
);
create index if not exists idx_candidate_roles_candidate on public.candidate_roles (candidate_id);
create index if not exists idx_candidate_roles_role      on public.candidate_roles (role_id);
-- Exactly-one primary: at most one is_primary=true per candidate (DB-enforced).
create unique index if not exists uniq_candidate_primary_role
  on public.candidate_roles (candidate_id) where is_primary;

-- Setting a role primary auto-demotes the candidate's previous primary.
create or replace function public.ensure_single_primary_role()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.is_primary then
    update public.candidate_roles
       set is_primary = false
     where candidate_id = new.candidate_id and id <> new.id and is_primary;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_candidate_roles_single_primary on public.candidate_roles;
create trigger trg_candidate_roles_single_primary
  before insert or update on public.candidate_roles
  for each row execute function public.ensure_single_primary_role();

-- Helper: the candidate's primary role name (used by matcher + UI).
create or replace function public.candidate_primary_role(p_candidate_id uuid)
returns text language sql stable security definer set search_path = public as $$
  select r.name from public.candidate_roles cr
    join public.roles r on r.id = cr.role_id
  where cr.candidate_id = p_candidate_id and cr.is_primary
  limit 1
$$;

-- Example role records.
insert into public.roles (name, description) values
  ('CSR', 'Customer Service Representative'),
  ('Front Desk Representative', 'Front desk / reception support'),
  ('Appointment Scheduler', 'Schedules and manages appointments'),
  ('Virtual Assistant', 'General remote administrative assistant'),
  ('Live Chat Support', 'Real-time chat support'),
  ('Billing Support', 'Billing and payments support'),
  ('Client Care Coordinator', 'Coordinates client care and follow-up')
on conflict (name) do nothing;

-- ---------------------------------------------------------------------------
-- 4. SKILLS (lookup) + CANDIDATE_SKILLS (normalized, searchable)
-- ---------------------------------------------------------------------------
create table if not exists public.skills (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  category   text not null,             -- Software | Customer Service | Administrative | Languages | ...
  created_at timestamptz not null default now(),
  unique (name, category)
);
create index if not exists idx_skills_category on public.skills (category);
create index if not exists idx_skills_name     on public.skills (lower(name));

create table if not exists public.candidate_skills (
  id                uuid primary key default gen_random_uuid(),
  candidate_id      uuid not null references public.candidates (id) on delete cascade,
  skill_id          uuid not null references public.skills (id)     on delete cascade,
  proficiency_level public.proficiency_level not null default 'intermediate',
  years_experience  integer check (years_experience >= 0),
  created_at        timestamptz not null default now(),
  unique (candidate_id, skill_id)
);
create index if not exists idx_candidate_skills_candidate    on public.candidate_skills (candidate_id);
create index if not exists idx_candidate_skills_skill        on public.candidate_skills (skill_id);
create index if not exists idx_candidate_skills_proficiency  on public.candidate_skills (proficiency_level);

-- Example skill records.
insert into public.skills (name, category) values
  ('AVImark','Software'), ('ezyVet','Software'), ('Cornerstone','Software'),
  ('Hippo','Software'), ('Shepherd','Software'), ('Instinct','Software'), ('Vetspire','Software'),
  ('Appointment Scheduling','Customer Service'), ('Phone Support','Customer Service'),
  ('Client Communication','Customer Service'), ('Conflict Resolution','Customer Service'),
  ('Email Management','Administrative'), ('Calendar Management','Administrative'),
  ('Medical Records','Administrative'), ('Data Entry','Administrative'),
  ('English','Languages'), ('Spanish','Languages'), ('French','Languages')
on conflict (name, category) do nothing;

-- ---------------------------------------------------------------------------
-- 5. RECRUITER_NOTES (staff-only, unlimited, newest-first)
-- ---------------------------------------------------------------------------
create table if not exists public.recruiter_notes (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id) on delete cascade,
  recruiter_id uuid references public.profiles (id) on delete set null,  -- author
  note         text not null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index if not exists idx_recruiter_notes_candidate
  on public.recruiter_notes (candidate_id, created_at desc);   -- newest-first
create index if not exists idx_recruiter_notes_recruiter on public.recruiter_notes (recruiter_id);

drop trigger if exists trg_recruiter_notes_updated_at on public.recruiter_notes;
create trigger trg_recruiter_notes_updated_at
  before update on public.recruiter_notes
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- 6. RECRUITER_TAGS (lookup) + CANDIDATE_TAGS (staff-only)
-- ---------------------------------------------------------------------------
create table if not exists public.recruiter_tags (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique,
  color      text,
  created_at timestamptz not null default now()
);

create table if not exists public.candidate_tags (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id)     on delete cascade,
  tag_id       uuid not null references public.recruiter_tags (id) on delete cascade,
  recruiter_id uuid references public.profiles (id) on delete set null,  -- who applied it
  created_at   timestamptz not null default now(),
  unique (candidate_id, tag_id)
);
create index if not exists idx_candidate_tags_candidate on public.candidate_tags (candidate_id);
create index if not exists idx_candidate_tags_tag       on public.candidate_tags (tag_id);
create index if not exists idx_candidate_tags_recruiter on public.candidate_tags (recruiter_id);

-- Example tag records.
insert into public.recruiter_tags (name, color) values
  ('High Priority','#e53935'), ('Fast Learner','#43a047'),
  ('Strong Communicator','#1e88e5'), ('Ready for Placement','#8e24aa'),
  ('Needs Coaching','#fb8c00'), ('Excellent Phone Presence','#00897b'),
  ('Spanish Speaker','#3949ab'), ('Night Shift','#5e35b1'), ('Follow Up','#fdd835')
on conflict (name) do nothing;

-- ---------------------------------------------------------------------------
-- 7. AUDIT triggers for the new candidate-linked / recruiter tables
-- ---------------------------------------------------------------------------
drop trigger if exists trg_audit_candidate_roles on public.candidate_roles;
create trigger trg_audit_candidate_roles
  after insert or update or delete on public.candidate_roles
  for each row execute function public.audit_trigger();
drop trigger if exists trg_audit_candidate_skills on public.candidate_skills;
create trigger trg_audit_candidate_skills
  after insert or update or delete on public.candidate_skills
  for each row execute function public.audit_trigger();
drop trigger if exists trg_audit_recruiter_notes on public.recruiter_notes;
create trigger trg_audit_recruiter_notes
  after insert or update or delete on public.recruiter_notes
  for each row execute function public.audit_trigger();
drop trigger if exists trg_audit_candidate_tags on public.candidate_tags;
create trigger trg_audit_candidate_tags
  after insert or update or delete on public.candidate_tags
  for each row execute function public.audit_trigger();

-- ---------------------------------------------------------------------------
-- 8. ROW-LEVEL SECURITY (mirrors existing model)
-- ---------------------------------------------------------------------------
alter table public.roles            enable row level security;
alter table public.candidate_roles  enable row level security;
alter table public.skills           enable row level security;
alter table public.candidate_skills enable row level security;
alter table public.recruiter_notes  enable row level security;
alter table public.recruiter_tags   enable row level security;
alter table public.candidate_tags   enable row level security;

-- roles & skills: read-only reference data for all authenticated; admin manages.
create policy "roles: read all" on public.roles for select to authenticated using (true);
create policy "roles: admin manage" on public.roles for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
create policy "skills: read all" on public.skills for select to authenticated using (true);
create policy "skills: admin manage" on public.skills for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- candidate_roles: candidate reads own; matched client reads; staff full CRUD.
create policy "candidate_roles: owner read" on public.candidate_roles for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "candidate_roles: staff read" on public.candidate_roles for select to authenticated
  using (public.is_staff());
create policy "candidate_roles: client read matched" on public.candidate_roles for select to authenticated
  using (public.client_can_view_candidate(candidate_id));
create policy "candidate_roles: staff manage" on public.candidate_roles for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- candidate_skills: same visibility pattern as candidate_roles.
create policy "candidate_skills: owner read" on public.candidate_skills for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "candidate_skills: staff read" on public.candidate_skills for select to authenticated
  using (public.is_staff());
create policy "candidate_skills: client read matched" on public.candidate_skills for select to authenticated
  using (public.client_can_view_candidate(candidate_id));
create policy "candidate_skills: staff manage" on public.candidate_skills for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- recruiter_notes: staff only — candidates & clients have NO access at all.
create policy "recruiter_notes: staff all" on public.recruiter_notes for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- recruiter_tags & candidate_tags: staff only — never visible to candidates/clients.
create policy "recruiter_tags: staff all" on public.recruiter_tags for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "candidate_tags: staff all" on public.candidate_tags for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ===========================================================================
-- 10. WORK HISTORY + EDUCATION (normalized; feed the client VetPod resume)
-- ===========================================================================
create table if not exists public.candidate_work_history (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id) on delete cascade,
  job_title    text not null,
  organization text,
  start_date   date,
  end_date     date,
  is_current   boolean not null default false,
  description  text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  check (end_date is null or start_date is null or end_date >= start_date)
);
create index if not exists idx_work_history_candidate
  on public.candidate_work_history (candidate_id, start_date desc);

create table if not exists public.candidate_education (
  id             uuid primary key default gen_random_uuid(),
  candidate_id   uuid not null references public.candidates (id) on delete cascade,
  institution    text not null,
  qualification  text,
  field_of_study text,
  start_year     integer check (start_year between 1900 and 2100),
  end_year       integer check (end_year between 1900 and 2100),
  description    text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  check (end_year is null or start_year is null or end_year >= start_year)
);
create index if not exists idx_education_candidate on public.candidate_education (candidate_id);

drop trigger if exists trg_work_history_updated_at on public.candidate_work_history;
create trigger trg_work_history_updated_at before update on public.candidate_work_history
  for each row execute function public.set_updated_at();
drop trigger if exists trg_education_updated_at on public.candidate_education;
create trigger trg_education_updated_at before update on public.candidate_education
  for each row execute function public.set_updated_at();

drop trigger if exists trg_audit_work_history on public.candidate_work_history;
create trigger trg_audit_work_history
  after insert or update or delete on public.candidate_work_history
  for each row execute function public.audit_trigger();
drop trigger if exists trg_audit_education on public.candidate_education;
create trigger trg_audit_education
  after insert or update or delete on public.candidate_education
  for each row execute function public.audit_trigger();

alter table public.candidate_work_history enable row level security;
alter table public.candidate_education    enable row level security;

-- Same visibility model as candidate_roles/skills: owner read, staff CRUD,
-- matched clients read (these are client-approved resume sections).
create policy "work_history: owner read" on public.candidate_work_history for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "work_history: staff read" on public.candidate_work_history for select to authenticated
  using (public.is_staff());
create policy "work_history: client read matched" on public.candidate_work_history for select to authenticated
  using (public.client_can_view_candidate(candidate_id));
create policy "work_history: staff manage" on public.candidate_work_history for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

create policy "education: owner read" on public.candidate_education for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "education: staff read" on public.candidate_education for select to authenticated
  using (public.is_staff());
create policy "education: client read matched" on public.candidate_education for select to authenticated
  using (public.client_can_view_candidate(candidate_id));
create policy "education: staff manage" on public.candidate_education for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ===========================================================================
-- 11. CLIENT-FACING VIEWS
--     These are the ONLY way clients read candidate detail. They are
--     SECURITY DEFINER (owner-run) views: they bypass base-table RLS so they
--     can project client-APPROVED columns (e.g. AI summary) while NEVER
--     exposing internal fields (rank_score, pipeline status, salary, weights,
--     notes, tags). Row access is gated by the explicit WHERE filter:
--       staff  OR  the candidate themselves  OR  a client matched to them.
-- ===========================================================================

-- 11a. VetPod Resume / Profile (assembled, client-approved data only).
create or replace view public.vetpod_resume as
select
  c.id as candidate_id,
  p.full_name,
  ai.summary                              as professional_summary,
  public.candidate_primary_role(c.id)     as primary_role,
  (select jsonb_agg(r.name order by r.name)
     from public.candidate_roles cr join public.roles r on r.id = cr.role_id
    where cr.candidate_id = c.id and not cr.is_primary)                 as secondary_roles,
  c.years_customer_service_experience,
  c.years_veterinary_experience,
  (select jsonb_agg(jsonb_build_object('name', s.name, 'proficiency', cs.proficiency_level, 'years', cs.years_experience))
     from public.candidate_skills cs join public.skills s on s.id = cs.skill_id
    where cs.candidate_id = c.id and s.category not in ('Software','Languages')) as skills,
  (select jsonb_agg(jsonb_build_object('name', s.name, 'proficiency', cs.proficiency_level, 'years', cs.years_experience))
     from public.candidate_skills cs join public.skills s on s.id = cs.skill_id
    where cs.candidate_id = c.id and s.category = 'Software')          as software,
  (select jsonb_agg(s.name order by s.name)
     from public.candidate_skills cs join public.skills s on s.id = cs.skill_id
    where cs.candidate_id = c.id and s.category = 'Languages')         as languages,
  c.country,
  c.timezone,
  c.weekly_hours_available,
  c.preferred_shift,
  c.earliest_start_date,
  (select jsonb_agg(jsonb_build_object('name', b.badge_name, 'awarded_at', b.awarded_at) order by b.awarded_at)
     from public.badges b where b.candidate_id = c.id)                 as badges,
  (select jsonb_agg(jsonb_build_object(
            'job_title', w.job_title, 'organization', w.organization,
            'start_date', w.start_date, 'end_date', w.end_date,
            'is_current', w.is_current, 'description', w.description) order by w.start_date desc)
     from public.candidate_work_history w where w.candidate_id = c.id) as work_history,
  (select jsonb_agg(jsonb_build_object(
            'institution', e.institution, 'qualification', e.qualification,
            'field_of_study', e.field_of_study, 'start_year', e.start_year,
            'end_year', e.end_year) order by e.end_year desc nulls last)
     from public.candidate_education e where e.candidate_id = c.id)    as education,
  (select cf.storage_path from public.candidate_files cf
    where cf.candidate_id = c.id and cf.file_type = 'profile_photo'
    order by cf.created_at desc limit 1)                               as profile_photo_path,
  (select cf.storage_path from public.candidate_files cf
    where cf.candidate_id = c.id and cf.file_type = 'vetpod_resume'
    order by cf.created_at desc limit 1)                               as vetpod_resume_path,
  (select cf.storage_path from public.candidate_files cf
    where cf.candidate_id = c.id and cf.file_type = 'intro_video'
    order by cf.created_at desc limit 1)                               as intro_video_path
from public.candidates c
  join public.profiles p on p.id = c.profile_id
  left join public.candidate_ai_profiles ai on ai.candidate_id = c.id
where public.is_staff()
   or c.profile_id = auth.uid()
   or public.client_can_view_candidate(c.id);

revoke all on public.vetpod_resume from anon;
grant select on public.vetpod_resume to authenticated;

-- 11b. Roleplay results (client-safe subset; no grading_criteria / weights).
create or replace view public.roleplay_results as
select
  rp.id,
  rp.candidate_id,
  rp.scenario_name,
  rp.score                       as overall_score,
  rp.assessment_score,
  rp.ai_feedback ->> 'summary'   as ai_assessment_summary,
  rp.audio_file_id,
  rp.completed_at
from public.roleplay_sessions rp
where public.is_staff()
   or rp.candidate_id = public.current_candidate_id()
   or public.client_can_view_candidate(rp.candidate_id);

revoke all on public.roleplay_results from anon;
grant select on public.roleplay_results to authenticated;

-- ============================================================================
-- End of candidate pool expansion
-- ============================================================================
