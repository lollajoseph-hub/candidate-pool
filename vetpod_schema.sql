-- ============================================================================
-- VetPod — FINAL production PostgreSQL schema for Supabase
-- Modules: Candidate Pool · Learning Platform · Client Matching
--          · Interview Analysis · Roleplay Engine · Badges
-- Roles:   admin · recruiter · candidate · client
--
-- Scale target: 100 candidates (MVP) → 10,000+ (future).
-- NO pgvector / embeddings / vector search. Structured matching + AI ranking.
--
-- Conventions:
--   * UUID PKs (gen_random_uuid) except profiles.id which mirrors auth.users.id
--   * timestamptz everywhere; updated_at auto-touched by trigger.
--   * RLS enabled on every table; role checks via SECURITY DEFINER helpers
--     (no recursive policy evaluation).
--   * Storage paths are namespaced by candidate id: "{candidate_id}/<file>".
--   * Course pass mark = 70 (see public.vetpod_pass_mark()).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 0. Extensions
-- ---------------------------------------------------------------------------
create extension if not exists "pgcrypto";        -- gen_random_uuid()
-- create extension if not exists "pg_cron";       -- optional: schedule expiry job

-- ---------------------------------------------------------------------------
-- 1. Enumerated types
-- ---------------------------------------------------------------------------
create type public.user_role as enum ('admin', 'recruiter', 'candidate', 'client');

-- Candidate lifecycle / training pipeline (Section 6).
-- DECISION: extend the candidate-level lifecycle enum to model the funnel,
-- and keep a SEPARATE per-course training_status (below). The candidate row
-- answers "where is this person in our pipeline"; candidate_courses answers
-- "what is the state of this specific course". Two responsibilities, two enums.
create type public.candidate_status as enum (
  'uploaded',
  'invited',
  'training_in_progress',
  'training_completed',
  'training_expired',
  'training_failed',
  'qualified',
  'placed',
  'inactive'
);

create type public.availability_status as enum
  ('available', 'open_to_offers', 'not_available');

create type public.candidate_file_type as enum
  -- client-facing assets
  ('vetpod_resume', 'profile_photo', 'intro_video', 'roleplay_audio',
  -- internal-only assets
   'original_resume', 'interview_video', 'certificate', 'license',
   'id_document', 'reference', 'other');

create type public.course_level as enum ('beginner', 'intermediate', 'advanced');

-- Per-course training state (Section 5). Distinct from candidate lifecycle.
create type public.training_status as enum
  ('enrolled', 'in_progress', 'completed', 'expired', 'training_failed', 'dropped');

create type public.request_status as enum
  ('draft', 'open', 'matching', 'filled', 'closed', 'cancelled');

create type public.match_status as enum
  ('recommended', 'reviewing', 'interviewing', 'shortlisted', 'rejected', 'hired');

create type public.placement_status as enum ('active', 'completed', 'terminated');

create type public.notification_type as enum
  ('training_failed', 'admin_review_required', 'course_expired', 'second_attempt_failed');

-- ---------------------------------------------------------------------------
-- 2. Shared helper functions
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- Configurable course/roleplay pass mark.
create or replace function public.vetpod_pass_mark()
returns numeric language sql immutable as $$ select 70::numeric $$;

-- ===========================================================================
-- 3. PROFILES (1:1 with auth.users — identity + role anchor)
-- ===========================================================================
create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  role        public.user_role not null default 'candidate',
  full_name   text,
  email       text,
  phone       text,
  avatar_url  text,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index idx_profiles_role on public.profiles (role);

create trigger trg_profiles_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, full_name, role)
  values (
    new.id,
    new.email,
    new.raw_user_meta_data ->> 'full_name',
    coalesce((new.raw_user_meta_data ->> 'role')::public.user_role, 'candidate')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- 3a. SECURITY DEFINER role helpers
-- ---------------------------------------------------------------------------
create or replace function public.current_role()
returns public.user_role
language sql stable security definer set search_path = public
as $$ select role from public.profiles where id = auth.uid() $$;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin') $$;

create or replace function public.is_recruiter()
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.profiles where id = auth.uid() and role = 'recruiter') $$;

create or replace function public.is_staff()
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.profiles
                     where id = auth.uid() and role in ('admin','recruiter')) $$;

-- ===========================================================================
-- 4. RECRUITERS
-- ===========================================================================
create table public.recruiters (
  id          uuid primary key default gen_random_uuid(),
  profile_id  uuid not null unique references public.profiles (id) on delete cascade,
  agency_name text,
  territory   text,
  seniority   text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index idx_recruiters_profile_id on public.recruiters (profile_id);

create trigger trg_recruiters_updated_at
  before update on public.recruiters
  for each row execute function public.set_updated_at();

create or replace function public.current_recruiter_id()
returns uuid language sql stable security definer set search_path = public
as $$ select id from public.recruiters where profile_id = auth.uid() $$;

-- ===========================================================================
-- 5. CANDIDATES (Module: Candidate Pool)
-- ===========================================================================
create table public.candidates (
  id               uuid primary key default gen_random_uuid(),
  profile_id       uuid not null unique references public.profiles (id) on delete cascade,
  recruiter_id     uuid references public.recruiters (id) on delete set null,
  headline         text,
  bio              text,
  specialization   text,
  years_experience integer check (years_experience >= 0),
  location         text,
  desired_salary   numeric(12,2),
  availability     public.availability_status not null default 'open_to_offers',
  status           public.candidate_status   not null default 'uploaded',
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index idx_candidates_profile_id     on public.candidates (profile_id);
create index idx_candidates_recruiter_id   on public.candidates (recruiter_id);
create index idx_candidates_status         on public.candidates (status);
create index idx_candidates_specialization on public.candidates (specialization);

create trigger trg_candidates_updated_at
  before update on public.candidates
  for each row execute function public.set_updated_at();

create or replace function public.current_candidate_id()
returns uuid language sql stable security definer set search_path = public
as $$ select id from public.candidates where profile_id = auth.uid() $$;

-- NOTE: public.client_can_view_candidate() is defined in Section 14a, after
-- candidate_matches and client_requests exist (it references both).

-- ===========================================================================
-- 6. CANDIDATE_FILES (metadata; binaries live in Storage buckets)
-- ===========================================================================
create table public.candidate_files (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id) on delete cascade,
  file_type    public.candidate_file_type not null default 'other',
  bucket_id    text,                          -- which Storage bucket
  storage_path text not null,                 -- "{candidate_id}/<file>"
  file_name    text not null,
  mime_type    text,
  size_bytes   bigint check (size_bytes >= 0),
  uploaded_by  uuid references public.profiles (id) on delete set null,
  created_at   timestamptz not null default now()
);
create index idx_candidate_files_candidate_id on public.candidate_files (candidate_id);
create index idx_candidate_files_file_type     on public.candidate_files (file_type);

-- ===========================================================================
-- 7. CANDIDATE_AI_PROFILES (structured AI ranking — no vectors)
-- ===========================================================================
create table public.candidate_ai_profiles (
  id            uuid primary key default gen_random_uuid(),
  candidate_id  uuid not null unique references public.candidates (id) on delete cascade,
  summary       text,
  skills        jsonb not null default '[]'::jsonb,
  strengths     jsonb not null default '[]'::jsonb,
  rank_score    numeric(5,2) check (rank_score between 0 and 100),
  model_version text,
  generated_at  timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index idx_candidate_ai_profiles_candidate_id on public.candidate_ai_profiles (candidate_id);

create trigger trg_candidate_ai_profiles_updated_at
  before update on public.candidate_ai_profiles
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- 8. COURSES (Module: Learning Platform)
-- ===========================================================================
create table public.courses (
  id               uuid primary key default gen_random_uuid(),
  title            text not null,
  description      text,
  category         text,
  level            public.course_level not null default 'beginner',
  duration_minutes integer check (duration_minutes >= 0),
  is_published     boolean not null default false,
  created_by       uuid references public.profiles (id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index idx_courses_is_published on public.courses (is_published);
create index idx_courses_category     on public.courses (category);

create trigger trg_courses_updated_at
  before update on public.courses
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- 9. CANDIDATE_COURSES (enrollment + 90-HOUR window, Section 5)
--    One row per (candidate, course). Retake = increment attempt_number and
--    reset enrolled_at; per-attempt history lives in course_attempts.
-- ===========================================================================
create table public.candidate_courses (
  id             uuid primary key default gen_random_uuid(),
  candidate_id   uuid not null references public.candidates (id) on delete cascade,
  course_id      uuid not null references public.courses (id)    on delete cascade,
  status         public.training_status not null default 'enrolled',
  attempt_number integer not null default 1 check (attempt_number between 1 and 2),
  progress       integer not null default 0 check (progress between 0 and 100),
  score          numeric(5,2) check (score between 0 and 100),
  enrolled_at    timestamptz not null default now(),
  expiry_date    timestamptz not null,        -- = enrolled_at + 90 hours (trigger)
  completed_at   timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  unique (candidate_id, course_id)
);
create index idx_candidate_courses_candidate_id on public.candidate_courses (candidate_id);
create index idx_candidate_courses_course_id    on public.candidate_courses (course_id);
create index idx_candidate_courses_status       on public.candidate_courses (status);
create index idx_candidate_courses_expiry       on public.candidate_courses (expiry_date)
  where status in ('enrolled','in_progress');

-- expiry_date = enrolled_at + 90 hours, (re)computed whenever enrolled_at is set.
create or replace function public.set_course_expiry()
returns trigger language plpgsql as $$
begin
  new.expiry_date := new.enrolled_at + interval '90 hours';
  return new;
end;
$$;

create trigger trg_candidate_courses_expiry
  before insert or update of enrolled_at on public.candidate_courses
  for each row execute function public.set_course_expiry();

create trigger trg_candidate_courses_updated_at
  before update on public.candidate_courses
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- 10. COURSE_ATTEMPTS (Section 3 — full course retakes, max 2)
-- ===========================================================================
create table public.course_attempts (
  id             uuid primary key default gen_random_uuid(),
  candidate_id   uuid not null references public.candidates (id) on delete cascade,
  course_id      uuid not null references public.courses (id)    on delete cascade,
  attempt_number integer not null check (attempt_number between 1 and 2),
  score          numeric(5,2) check (score between 0 and 100),
  started_at     timestamptz not null default now(),
  completed_at   timestamptz,
  created_at     timestamptz not null default now(),
  unique (candidate_id, course_id, attempt_number)
);
create index idx_course_attempts_candidate_id on public.course_attempts (candidate_id);
create index idx_course_attempts_course_id    on public.course_attempts (course_id);

-- ===========================================================================
-- 11. BADGES (Section 4 — earned certifications/achievements)
-- ===========================================================================
create table public.badges (
  id                uuid primary key default gen_random_uuid(),
  candidate_id      uuid not null references public.candidates (id) on delete cascade,
  course_id         uuid references public.courses (id) on delete set null,
  badge_name        text not null,
  badge_description text,
  badge_image_url   text,
  awarded_at        timestamptz not null default now(),
  created_at        timestamptz not null default now(),
  unique (candidate_id, course_id)             -- one badge per course
);
create index idx_badges_candidate_id on public.badges (candidate_id);
create index idx_badges_course_id    on public.badges (course_id);

-- ===========================================================================
-- 12. CLIENT_REQUESTS (Module: Client Matching)
-- ===========================================================================
create table public.client_requests (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid not null references public.profiles (id)   on delete cascade,
  recruiter_id   uuid references public.recruiters (id)          on delete set null,
  title          text not null,
  description    text,
  role_needed    text,
  specialization text,
  location       text,
  headcount      integer not null default 1 check (headcount > 0),
  budget_min     numeric(12,2),
  budget_max     numeric(12,2),
  status         public.request_status not null default 'open',
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  check (budget_max is null or budget_min is null or budget_max >= budget_min)
);
create index idx_client_requests_client_id    on public.client_requests (client_id);
create index idx_client_requests_recruiter_id on public.client_requests (recruiter_id);
create index idx_client_requests_status       on public.client_requests (status);

create trigger trg_client_requests_updated_at
  before update on public.client_requests
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- 13. CANDIDATE_MATCHES (AI-ranked recommendations; typically top 4 per request)
-- ===========================================================================
create table public.candidate_matches (
  id                uuid primary key default gen_random_uuid(),
  client_request_id uuid not null references public.client_requests (id) on delete cascade,
  candidate_id      uuid not null references public.candidates (id)      on delete cascade,
  match_score       numeric(5,2) check (match_score between 0 and 100),
  match_reason      text,
  status            public.match_status not null default 'recommended',
  created_at        timestamptz not null default now(),
  unique (client_request_id, candidate_id)
);
create index idx_candidate_matches_request_id   on public.candidate_matches (client_request_id);
create index idx_candidate_matches_candidate_id on public.candidate_matches (candidate_id);
create index idx_candidate_matches_status       on public.candidate_matches (status);

-- ===========================================================================
-- 14. PLACEMENTS (confirmed hires)
-- ===========================================================================
create table public.placements (
  id                uuid primary key default gen_random_uuid(),
  candidate_id      uuid not null references public.candidates (id)  on delete restrict,
  client_id         uuid not null references public.profiles (id)    on delete restrict,
  client_request_id uuid references public.client_requests (id)      on delete set null,
  position_title    text not null,
  placement_date    date not null default current_date,
  status            public.placement_status not null default 'active',
  notes             text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
create index idx_placements_candidate_id on public.placements (candidate_id);
create index idx_placements_client_id    on public.placements (client_id);
create index idx_placements_status       on public.placements (status);

create trigger trg_placements_updated_at
  before update on public.placements
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- 14a. Client visibility gate (Section 7) — defined here because it references
-- candidate_matches and client_requests. TRUE only if the candidate was
-- recommended to the current client through one of THEIR OWN client_requests.
-- SECURITY DEFINER so it bypasses RLS on the joined tables (no recursion).
-- ---------------------------------------------------------------------------
create or replace function public.client_can_view_candidate(p_candidate_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (
    select 1
    from public.candidate_matches cm
    join public.client_requests cr on cr.id = cm.client_request_id
    where cm.candidate_id = p_candidate_id
      and cr.client_id = auth.uid()
  );
$$;

-- ===========================================================================
-- 15. INTERVIEW_ANALYSIS (Module 1 — AI analysis of interview videos)
-- ===========================================================================
create table public.interview_analysis (
  id                        uuid primary key default gen_random_uuid(),
  candidate_id              uuid not null references public.candidates (id)     on delete cascade,
  interview_video_file_id   uuid references public.candidate_files (id)         on delete set null,
  transcript                text,
  communication_score       numeric(5,2) check (communication_score       between 0 and 100),
  professionalism_score     numeric(5,2) check (professionalism_score     between 0 and 100),
  confidence_score          numeric(5,2) check (confidence_score          between 0 and 100),
  veterinary_knowledge_score numeric(5,2) check (veterinary_knowledge_score between 0 and 100),
  strengths                 jsonb not null default '[]'::jsonb,
  weaknesses                jsonb not null default '[]'::jsonb,
  recommendations           jsonb not null default '[]'::jsonb,
  analyzed_at               timestamptz,
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);
create index idx_interview_analysis_candidate_id on public.interview_analysis (candidate_id);
create index idx_interview_analysis_video_file   on public.interview_analysis (interview_video_file_id);

create trigger trg_interview_analysis_updated_at
  before update on public.interview_analysis
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- 16. ROLEPLAY_SESSIONS (Module 2 — AI roleplay; max 2 attempts per scenario)
-- ===========================================================================
create table public.roleplay_sessions (
  id              uuid primary key default gen_random_uuid(),
  candidate_id    uuid not null references public.candidates (id) on delete cascade,
  course_id       uuid references public.courses (id)            on delete set null,
  scenario_name   text not null,
  attempt_number  integer not null check (attempt_number between 1 and 2),
  audio_file_id   uuid references public.candidate_files (id)    on delete set null,
  transcript      text,
  score            numeric(5,2) check (score between 0 and 100),       -- overall roleplay score
  assessment_score numeric(5,2) check (assessment_score between 0 and 100), -- AI assessment score
  grading_criteria jsonb not null default '{}'::jsonb,
  ai_feedback     jsonb not null default '{}'::jsonb,           -- retained permanently
  completed_at    timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (candidate_id, course_id, scenario_name, attempt_number)
);
create index idx_roleplay_candidate_id on public.roleplay_sessions (candidate_id);
create index idx_roleplay_course_id    on public.roleplay_sessions (course_id);
create index idx_roleplay_scenario     on public.roleplay_sessions (scenario_name);

create trigger trg_roleplay_sessions_updated_at
  before update on public.roleplay_sessions
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- 17. ADMIN_NOTIFICATIONS (drives "admin notification required" rules)
-- ===========================================================================
create table public.admin_notifications (
  id           uuid primary key default gen_random_uuid(),
  type         public.notification_type not null,
  candidate_id uuid references public.candidates (id) on delete cascade,
  course_id    uuid references public.courses (id)    on delete set null,
  message      text not null,
  is_read      boolean not null default false,
  created_at   timestamptz not null default now()
);
create index idx_admin_notifications_unread on public.admin_notifications (is_read) where is_read = false;
create index idx_admin_notifications_candidate on public.admin_notifications (candidate_id);

-- ===========================================================================
-- 18. ATTEMPT-LIMIT ENFORCEMENT (max 2 — courses & roleplay)
-- ===========================================================================
-- Course attempts: auto-number, reject the 3rd.
create or replace function public.enforce_course_attempt_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare existing int;
begin
  select count(*) into existing
  from public.course_attempts
  where candidate_id = new.candidate_id and course_id = new.course_id;

  if existing >= 2 then
    raise exception 'Maximum of 2 course attempts reached for candidate % course %',
      new.candidate_id, new.course_id using errcode = 'check_violation';
  end if;

  if new.attempt_number is null then
    new.attempt_number := existing + 1;
  end if;
  return new;
end;
$$;

create trigger trg_course_attempts_limit
  before insert on public.course_attempts
  for each row execute function public.enforce_course_attempt_limit();

-- Roleplay attempts: auto-number, reject the 3rd (per scenario).
create or replace function public.enforce_roleplay_attempt_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare existing int;
begin
  select count(*) into existing
  from public.roleplay_sessions
  where candidate_id = new.candidate_id
    and coalesce(course_id, '00000000-0000-0000-0000-000000000000') =
        coalesce(new.course_id, '00000000-0000-0000-0000-000000000000')
    and scenario_name = new.scenario_name;

  if existing >= 2 then
    raise exception 'Maximum of 2 roleplay attempts reached for scenario %',
      new.scenario_name using errcode = 'check_violation';
  end if;

  if new.attempt_number is null then
    new.attempt_number := existing + 1;
  end if;
  return new;
end;
$$;

create trigger trg_roleplay_attempt_limit
  before insert on public.roleplay_sessions
  for each row execute function public.enforce_roleplay_attempt_limit();

-- ===========================================================================
-- 19. COURSE RESULT → STATUS, NOTIFICATIONS, BADGES
-- ===========================================================================
-- When a course attempt is completed: pass => mark course completed;
-- fail on 2nd attempt => training_failed + admin notification.
create or replace function public.handle_course_attempt_result()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.completed_at is null then
    return new;
  end if;

  if new.score >= public.vetpod_pass_mark() then
    update public.candidate_courses
       set status = 'completed', score = new.score, completed_at = new.completed_at
     where candidate_id = new.candidate_id and course_id = new.course_id;
  else
    if new.attempt_number >= 2 then
      update public.candidate_courses
         set status = 'training_failed', score = new.score
       where candidate_id = new.candidate_id and course_id = new.course_id;

      insert into public.admin_notifications (type, candidate_id, course_id, message)
      values ('training_failed', new.candidate_id, new.course_id,
              'Candidate failed course after 2 attempts — admin review required.');
    else
      update public.candidate_courses
         set status = 'in_progress', score = new.score
       where candidate_id = new.candidate_id and course_id = new.course_id;
    end if;
  end if;
  return new;
end;
$$;

create trigger trg_course_attempt_result
  after insert or update of completed_at, score on public.course_attempts
  for each row execute function public.handle_course_attempt_result();

-- Auto-award a badge when a course is completed; keep candidate lifecycle in
-- sync with the per-course training_status.
create or replace function public.sync_candidate_course_status()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_title text;
begin
  if new.status is distinct from old.status then
    if new.status = 'completed' then
      select title into v_title from public.courses where id = new.course_id;
      insert into public.badges (candidate_id, course_id, badge_name, badge_description)
      values (new.candidate_id, new.course_id,
              coalesce(v_title, 'Course') || ' — Completed',
              'Automatically awarded on successful course completion.')
      on conflict (candidate_id, course_id) do nothing;

      update public.candidates set status = 'training_completed'
       where id = new.candidate_id and status <> 'placed';

    elsif new.status = 'expired' then
      update public.candidates set status = 'training_expired'
       where id = new.candidate_id and status <> 'placed';

    elsif new.status = 'training_failed' then
      update public.candidates set status = 'training_failed'
       where id = new.candidate_id and status <> 'placed';

      insert into public.admin_notifications (type, candidate_id, course_id, message)
      values ('admin_review_required', new.candidate_id, new.course_id,
              'Candidate marked training_failed — admin review required.');

    elsif new.status in ('enrolled','in_progress') then
      update public.candidates set status = 'training_in_progress'
       where id = new.candidate_id and status in ('uploaded','invited','training_expired');
    end if;
  end if;
  return new;
end;
$$;

create trigger trg_candidate_courses_sync
  after update of status on public.candidate_courses
  for each row execute function public.sync_candidate_course_status();

-- ===========================================================================
-- 20. 90-HOUR EXPIRY SWEEP (run on a schedule)
--     Marks overdue, incomplete enrollments as 'expired' (fires sync trigger).
-- ===========================================================================
create or replace function public.expire_overdue_courses()
returns integer language plpgsql security definer set search_path = public as $$
declare affected int;
begin
  with updated as (
    update public.candidate_courses
       set status = 'expired'
     where status in ('enrolled','in_progress')
       and expiry_date < now()
    returning 1
  )
  select count(*) into affected from updated;
  return affected;
end;
$$;
-- Schedule (requires pg_cron). Run every 15 minutes:
-- select cron.schedule('vetpod-expire-courses', '*/15 * * * *',
--                      $$ select public.expire_overdue_courses(); $$);

-- ===========================================================================
-- 20b. Additional foreign-key covering indexes (delete-safety + scale)
-- ===========================================================================
create index if not exists idx_candidate_files_uploaded_by    on public.candidate_files (uploaded_by);
create index if not exists idx_courses_created_by             on public.courses (created_by);
create index if not exists idx_placements_client_request_id   on public.placements (client_request_id);
create index if not exists idx_roleplay_audio_file_id         on public.roleplay_sessions (audio_file_id);
create index if not exists idx_admin_notifications_course_id  on public.admin_notifications (course_id);

-- ===========================================================================
-- 21. ROW-LEVEL SECURITY
-- ===========================================================================
alter table public.profiles              enable row level security;
alter table public.recruiters            enable row level security;
alter table public.candidates            enable row level security;
alter table public.candidate_files       enable row level security;
alter table public.candidate_ai_profiles enable row level security;
alter table public.courses               enable row level security;
alter table public.candidate_courses     enable row level security;
alter table public.course_attempts       enable row level security;
alter table public.badges                enable row level security;
alter table public.client_requests       enable row level security;
alter table public.candidate_matches     enable row level security;
alter table public.placements            enable row level security;
alter table public.interview_analysis    enable row level security;
alter table public.roleplay_sessions     enable row level security;
alter table public.admin_notifications   enable row level security;

-- ---- profiles --------------------------------------------------------------
create policy "profiles: read own" on public.profiles for select to authenticated
  using (id = auth.uid());
create policy "profiles: staff read all" on public.profiles for select to authenticated
  using (public.is_staff());
create policy "profiles: update own" on public.profiles for update to authenticated
  using (id = auth.uid())
  with check (id = auth.uid() and role = public.current_role());  -- no self-promotion
create policy "profiles: admin manage all" on public.profiles for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ---- recruiters ------------------------------------------------------------
create policy "recruiters: read own" on public.recruiters for select to authenticated
  using (profile_id = auth.uid());
create policy "recruiters: staff read all" on public.recruiters for select to authenticated
  using (public.is_staff());
create policy "recruiters: admin manage" on public.recruiters for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ---- candidates (Section 7: clients see matched-only, never the full pool) --
create policy "candidates: read own" on public.candidates for select to authenticated
  using (profile_id = auth.uid());
create policy "candidates: staff read all" on public.candidates for select to authenticated
  using (public.is_staff());
-- NOTE: clients have NO direct read on candidates (would leak pipeline status,
-- desired_salary, recruiter_id, etc.). Clients read the client-safe public.vetpod_resume
-- view instead (see vetpod_candidate_pool.sql). Candidate columns approved for clients
-- are projected there; everything internal stays on this table, staff/owner only.
create policy "candidates: update own" on public.candidates for update to authenticated
  using (profile_id = auth.uid()) with check (profile_id = auth.uid());
create policy "candidates: staff manage" on public.candidates for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---- candidate_files -------------------------------------------------------
create policy "candidate_files: owner or staff read" on public.candidate_files for select to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff());
-- Matched clients see ONLY client-facing assets (never original_resume / interview_video / etc.).
create policy "candidate_files: client read client-facing" on public.candidate_files for select to authenticated
  using (public.client_can_view_candidate(candidate_id)
         and file_type in ('vetpod_resume','profile_photo','intro_video','roleplay_audio'));
create policy "candidate_files: owner or staff write" on public.candidate_files for insert to authenticated
  with check (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "candidate_files: owner or staff modify" on public.candidate_files for update to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff())
  with check (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "candidate_files: owner or staff delete" on public.candidate_files for delete to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff());

-- ---- candidate_ai_profiles -------------------------------------------------
create policy "ai_profiles: owner or staff read" on public.candidate_ai_profiles for select to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "ai_profiles: staff write" on public.candidate_ai_profiles for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---- courses ---------------------------------------------------------------
create policy "courses: read published" on public.courses for select to authenticated
  using (is_published or public.is_staff());
create policy "courses: admin manage" on public.courses for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ---- candidate_courses -----------------------------------------------------
create policy "candidate_courses: owner or staff read" on public.candidate_courses for select to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "candidate_courses: self enroll" on public.candidate_courses for insert to authenticated
  with check (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "candidate_courses: owner or staff update" on public.candidate_courses for update to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff())
  with check (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "candidate_courses: staff delete" on public.candidate_courses for delete to authenticated
  using (public.is_staff());

-- ---- course_attempts -------------------------------------------------------
create policy "course_attempts: owner or staff read" on public.course_attempts for select to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "course_attempts: self or staff insert" on public.course_attempts for insert to authenticated
  with check (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "course_attempts: owner or staff update" on public.course_attempts for update to authenticated
  using (candidate_id = public.current_candidate_id() or public.is_staff())
  with check (candidate_id = public.current_candidate_id() or public.is_staff());

-- ---- badges (Section 4: candidate + staff + matched clients can view) -------
create policy "badges: owner read" on public.badges for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "badges: staff read" on public.badges for select to authenticated
  using (public.is_staff());
create policy "badges: client read matched" on public.badges for select to authenticated
  using (public.client_can_view_candidate(candidate_id));
create policy "badges: staff manage" on public.badges for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---- client_requests -------------------------------------------------------
create policy "client_requests: read own client" on public.client_requests for select to authenticated
  using (client_id = auth.uid());
create policy "client_requests: staff read all" on public.client_requests for select to authenticated
  using (public.is_staff());
create policy "client_requests: client create" on public.client_requests for insert to authenticated
  with check (client_id = auth.uid() or public.is_staff());
create policy "client_requests: client update own" on public.client_requests for update to authenticated
  using (client_id = auth.uid() or public.is_staff())
  with check (client_id = auth.uid() or public.is_staff());
create policy "client_requests: staff or owner delete" on public.client_requests for delete to authenticated
  using (client_id = auth.uid() or public.is_admin());

-- ---- candidate_matches (clients are READ-ONLY; staff drive all changes) -----
create policy "matches: client read own request" on public.candidate_matches for select to authenticated
  using (exists (select 1 from public.client_requests cr
                 where cr.id = client_request_id and cr.client_id = auth.uid()));
create policy "matches: candidate read own" on public.candidate_matches for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "matches: staff read all" on public.candidate_matches for select to authenticated
  using (public.is_staff());
create policy "matches: staff manage" on public.candidate_matches for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
-- NOTE: no client INSERT/UPDATE/DELETE policy => clients cannot modify matches.

-- ---- placements ------------------------------------------------------------
create policy "placements: client read own" on public.placements for select to authenticated
  using (client_id = auth.uid());
create policy "placements: candidate read own" on public.placements for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "placements: staff read all" on public.placements for select to authenticated
  using (public.is_staff());
create policy "placements: staff manage" on public.placements for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---- interview_analysis (sensitive: candidate + staff only, no clients) -----
create policy "interview_analysis: owner read" on public.interview_analysis for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "interview_analysis: staff read" on public.interview_analysis for select to authenticated
  using (public.is_staff());
create policy "interview_analysis: staff manage" on public.interview_analysis for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---- roleplay_sessions (candidate read own; staff manage) -------------------
create policy "roleplay: owner read" on public.roleplay_sessions for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "roleplay: staff read" on public.roleplay_sessions for select to authenticated
  using (public.is_staff());
create policy "roleplay: self or staff insert" on public.roleplay_sessions for insert to authenticated
  with check (candidate_id = public.current_candidate_id() or public.is_staff());
create policy "roleplay: staff manage" on public.roleplay_sessions for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---- admin_notifications (admins only) -------------------------------------
create policy "admin_notifications: admin all" on public.admin_notifications for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ===========================================================================
-- 22. STORAGE BUCKETS + POLICIES (Section 8)
--     All private. Object path convention: "{candidate_id}/<filename>".
-- ===========================================================================
insert into storage.buckets (id, name, public) values
  ('candidate-resumes', 'candidate-resumes', false),   -- internal: original_resume
  ('vetpod-resumes',    'vetpod-resumes',    false),   -- client-facing: vetpod_resume
  ('candidate-photos',  'candidate-photos',  false),   -- client-facing: profile_photo
  ('intro-videos',      'intro-videos',      false),   -- client-facing: intro_video
  ('interview-videos',  'interview-videos',  false),   -- internal: interview_video
  ('roleplay-audio',    'roleplay-audio',    false),   -- client-facing: roleplay_audio
  ('course-assets',     'course-assets',     false)
on conflict (id) do nothing;

-- Helper: first path segment as the owning candidate id.
create or replace function public.storage_candidate_id(p_name text)
returns uuid language sql immutable as $$
  select nullif((string_to_array(p_name, '/'))[1], '')::uuid
$$;

-- candidate-resumes: candidate owns own folder; staff full; clients NONE.
create policy "resumes: owner or staff read" on storage.objects for select to authenticated
  using (bucket_id = 'candidate-resumes'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "resumes: owner or staff write" on storage.objects for insert to authenticated
  with check (bucket_id = 'candidate-resumes'
              and (public.is_staff()
                   or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "resumes: owner or staff modify" on storage.objects for update to authenticated
  using (bucket_id = 'candidate-resumes'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "resumes: owner or staff delete" on storage.objects for delete to authenticated
  using (bucket_id = 'candidate-resumes'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));

-- candidate-photos: like resumes, PLUS matched clients may read (profile photo).
create policy "photos: read (owner/staff/matched client)" on storage.objects for select to authenticated
  using (bucket_id = 'candidate-photos'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()
              or public.client_can_view_candidate(public.storage_candidate_id(name))));
create policy "photos: owner or staff write" on storage.objects for insert to authenticated
  with check (bucket_id = 'candidate-photos'
              and (public.is_staff()
                   or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "photos: owner or staff modify" on storage.objects for update to authenticated
  using (bucket_id = 'candidate-photos'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "photos: owner or staff delete" on storage.objects for delete to authenticated
  using (bucket_id = 'candidate-photos'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));

-- interview-videos: candidate may read own; staff full; clients NONE.
create policy "videos: owner or staff read" on storage.objects for select to authenticated
  using (bucket_id = 'interview-videos'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "videos: staff write" on storage.objects for insert to authenticated
  with check (bucket_id = 'interview-videos' and public.is_staff());
create policy "videos: staff modify" on storage.objects for update to authenticated
  using (bucket_id = 'interview-videos' and public.is_staff());
create policy "videos: staff delete" on storage.objects for delete to authenticated
  using (bucket_id = 'interview-videos' and public.is_staff());

-- roleplay-audio: owner + staff manage; matched clients may READ (client-facing).
create policy "audio: owner or staff read" on storage.objects for select to authenticated
  using (bucket_id = 'roleplay-audio'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "audio: client read matched" on storage.objects for select to authenticated
  using (bucket_id = 'roleplay-audio'
         and public.client_can_view_candidate(public.storage_candidate_id(name)));
create policy "audio: owner or staff write" on storage.objects for insert to authenticated
  with check (bucket_id = 'roleplay-audio'
              and (public.is_staff()
                   or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "audio: owner or staff modify" on storage.objects for update to authenticated
  using (bucket_id = 'roleplay-audio'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));
create policy "audio: owner or staff delete" on storage.objects for delete to authenticated
  using (bucket_id = 'roleplay-audio'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()));

-- course-assets: all authenticated users may read; only admins manage.
create policy "course-assets: authenticated read" on storage.objects for select to authenticated
  using (bucket_id = 'course-assets');
create policy "course-assets: admin write" on storage.objects for insert to authenticated
  with check (bucket_id = 'course-assets' and public.is_admin());
create policy "course-assets: admin modify" on storage.objects for update to authenticated
  using (bucket_id = 'course-assets' and public.is_admin());
create policy "course-assets: admin delete" on storage.objects for delete to authenticated
  using (bucket_id = 'course-assets' and public.is_admin());

-- vetpod-resumes (client-facing): staff generate/manage; owner + matched clients read.
create policy "vetpod-resume: read" on storage.objects for select to authenticated
  using (bucket_id = 'vetpod-resumes'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()
              or public.client_can_view_candidate(public.storage_candidate_id(name))));
create policy "vetpod-resume: staff write" on storage.objects for insert to authenticated
  with check (bucket_id = 'vetpod-resumes' and public.is_staff());
create policy "vetpod-resume: staff modify" on storage.objects for update to authenticated
  using (bucket_id = 'vetpod-resumes' and public.is_staff());
create policy "vetpod-resume: staff delete" on storage.objects for delete to authenticated
  using (bucket_id = 'vetpod-resumes' and public.is_staff());

-- intro-videos (client-facing): recruiter uploads; owner + matched clients read.
create policy "intro-video: read" on storage.objects for select to authenticated
  using (bucket_id = 'intro-videos'
         and (public.is_staff()
              or public.storage_candidate_id(name) = public.current_candidate_id()
              or public.client_can_view_candidate(public.storage_candidate_id(name))));
create policy "intro-video: staff write" on storage.objects for insert to authenticated
  with check (bucket_id = 'intro-videos' and public.is_staff());
create policy "intro-video: staff modify" on storage.objects for update to authenticated
  using (bucket_id = 'intro-videos' and public.is_staff());
create policy "intro-video: staff delete" on storage.objects for delete to authenticated
  using (bucket_id = 'intro-videos' and public.is_staff());

-- ===========================================================================
-- 23. AUDIT_LOGS (immutable change history)
-- ===========================================================================
create table public.audit_logs (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid references public.profiles (id) on delete set null,  -- null = system
  entity_type text not null,                 -- table name
  entity_id   text,                          -- affected row id (text: generic)
  action      text not null,                 -- INSERT | UPDATE | DELETE
  old_values  jsonb,
  new_values  jsonb,
  created_at  timestamptz not null default now()
);
create index idx_audit_logs_entity   on public.audit_logs (entity_type, entity_id);
create index idx_audit_logs_user_id  on public.audit_logs (user_id);
create index idx_audit_logs_created  on public.audit_logs (created_at);

-- Generic row-level audit trigger. SECURITY DEFINER so the insert into
-- audit_logs is not blocked by RLS regardless of who triggered the change.
create or replace function public.audit_trigger()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_old jsonb; v_new jsonb; v_id text;
begin
  if tg_op = 'DELETE' then
    v_old := to_jsonb(old); v_new := null;          v_id := old.id::text;
  elsif tg_op = 'UPDATE' then
    v_old := to_jsonb(old); v_new := to_jsonb(new); v_id := new.id::text;
  else -- INSERT
    v_old := null;          v_new := to_jsonb(new); v_id := new.id::text;
  end if;

  insert into public.audit_logs (user_id, entity_type, entity_id, action, old_values, new_values)
  values (auth.uid(), tg_table_name, v_id, tg_op, v_old, v_new);

  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$$;

create trigger trg_audit_candidates
  after insert or update or delete on public.candidates
  for each row execute function public.audit_trigger();
create trigger trg_audit_client_requests
  after insert or update or delete on public.client_requests
  for each row execute function public.audit_trigger();
create trigger trg_audit_candidate_matches
  after insert or update or delete on public.candidate_matches
  for each row execute function public.audit_trigger();
create trigger trg_audit_placements
  after insert or update or delete on public.placements
  for each row execute function public.audit_trigger();

-- ===========================================================================
-- 24. NOTIFICATIONS (general, user-facing — distinct from admin_notifications)
-- ===========================================================================
create table public.notifications (
  id           uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles (id) on delete cascade,
  title        text not null,
  message      text,
  type         text not null default 'info',
  read         boolean not null default false,
  created_at   timestamptz not null default now()
);
create index idx_notifications_recipient on public.notifications (recipient_id, read);
create index idx_notifications_created    on public.notifications (created_at);

-- ===========================================================================
-- 25. RLS for audit_logs + notifications
-- ===========================================================================
alter table public.audit_logs    enable row level security;
alter table public.notifications enable row level security;

-- audit_logs: admins read only; writes happen via SECURITY DEFINER trigger.
create policy "audit_logs: admin read" on public.audit_logs for select to authenticated
  using (public.is_admin());

-- notifications: recipients read & mark their own read; staff may send; admins all.
create policy "notifications: recipient read own" on public.notifications for select to authenticated
  using (recipient_id = auth.uid());
create policy "notifications: recipient mark read" on public.notifications for update to authenticated
  using (recipient_id = auth.uid()) with check (recipient_id = auth.uid());
create policy "notifications: staff send" on public.notifications for insert to authenticated
  with check (public.is_staff());
create policy "notifications: admin manage" on public.notifications for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ===========================================================================
-- 26. NOTIFICATIONS column-level hardening
--     RLS controls WHO may update a notification (recipient own / admin).
--     This BEFORE UPDATE trigger controls WHICH columns a non-staff recipient
--     may change: only `read`. Everything else is immutable for them.
--     Staff/admin and the service role (auth.uid() IS NULL) update freely.
-- ===========================================================================
create or replace function public.enforce_notification_update()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- Service role / server-side (no JWT) and staff/admin may update any column.
  if auth.uid() is null or public.is_staff() then
    return new;
  end if;

  -- Non-staff recipient: only `read` may change; all other fields are frozen.
  if new.id           is distinct from old.id
     or new.recipient_id is distinct from old.recipient_id
     or new.title        is distinct from old.title
     or new.message      is distinct from old.message
     or new.type         is distinct from old.type
     or new.created_at   is distinct from old.created_at then
    raise exception 'Only the read status of a notification may be modified'
      using errcode = '42501';   -- insufficient_privilege
  end if;

  return new;
end;
$$;

create trigger trg_notifications_guard_update
  before update on public.notifications
  for each row execute function public.enforce_notification_update();

-- ============================================================================
-- End of final schema
-- ============================================================================
