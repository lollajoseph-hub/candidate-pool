-- ============================================================================
-- VetPod — Learning Architecture Extension (ADDITIVE, backward compatible)
-- Run LAST: after vetpod_schema.sql, vetpod_candidate_pool.sql,
--   vetpod_match_function.sql, vetpod_final_backend_patch.sql,
--   vetpod_learning_platform.sql, vetpod_learning_completion.sql.
--
-- Adds, without breaking the existing course/module/lesson/assessment model:
--   * Certification TRACKS + reusable courses (M:N)  + track enrollments
--   * Curriculum VERSIONING (track versions, version course-sets, lesson
--     content snapshots)
--   * Future AI TUTORING (sessions + messages)
--   * Future ANALYTICS (append-only learning_events)
--   * MULTIPLE ASSESSMENTS PER MODULE (the one justified relaxation; see §A)
--
-- Security model preserved: RLS on every new table (staff CRUD; candidate
-- own/published-read; clients none), audit via shared audit_trigger(),
-- SECURITY DEFINER helpers. Existing rows/behaviour are unchanged.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 0. New enums (guarded)
-- ---------------------------------------------------------------------------
do $$ begin
  if not exists (select 1 from pg_type where typname='curriculum_status') then
    create type public.curriculum_status as enum ('draft','published','archived');
  end if;
  if not exists (select 1 from pg_type where typname='track_enrollment_status') then
    create type public.track_enrollment_status as enum ('enrolled','in_progress','completed','withdrawn');
  end if;
  if not exists (select 1 from pg_type where typname='tutor_role') then
    create type public.tutor_role as enum ('system','user','assistant');
  end if;
end $$;

-- ===========================================================================
-- A. MULTIPLE ASSESSMENTS PER MODULE  (justified relaxation)
--    Rationale: production needs >1 assessment per module (e.g. knowledge
--    check + graded quiz + remediation). Forking a parallel assessment engine
--    would duplicate questions/options/attempts/grading and create divergent
--    code paths (tech debt). Instead we relax the single-assessment limit and
--    REUSE the existing engine. Fully backward compatible:
--      * existing rows keep one assessment per module;
--      * new columns are defaulted so existing INSERTs/logic are unchanged;
--      * is_module_complete() now requires every REQUIRED assessment to pass —
--        identical to before when a module has exactly one required assessment.
-- ===========================================================================
-- Drop the unique(module_id) constraint (whatever its generated name is).
do $$
declare c text;
begin
  select conname into c from pg_constraint
   where conrelid='public.module_assessments'::regclass and contype='u'
     and conkey = array[(select attnum from pg_attribute
                         where attrelid='public.module_assessments'::regclass and attname='module_id')];
  if c is not null then execute format('alter table public.module_assessments drop constraint %I', c); end if;
end $$;

alter table public.module_assessments
  add column if not exists kind          text    not null default 'graded',   -- graded | practice | remediation | ...
  add column if not exists is_required   boolean not null default true,       -- gates module completion?
  add column if not exists display_order integer not null default 0;

create index if not exists idx_module_assessments_module_order
  on public.module_assessments (module_id, display_order);

-- Generalized completion: all published lessons done AND every REQUIRED
-- assessment of the module has a passing attempt.
create or replace function public.is_module_complete(p_candidate uuid, p_module uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select
    not exists (
      select 1 from public.lessons l
      where l.module_id = p_module and l.is_published
        and not exists (select 1 from public.lesson_progress lp
                        where lp.candidate_id = p_candidate and lp.lesson_id = l.id and lp.completed)
    )
    and not exists (
      select 1 from public.module_assessments ma
      where ma.module_id = p_module and coalesce(ma.is_required, true)
        and not exists (select 1 from public.candidate_assessment_attempts a
                        where a.assessment_id = ma.id and a.candidate_id = p_candidate and a.passed)
    )
$$;

-- module_progress now aggregates required assessments (keys kept; counts added)
create or replace function public.module_progress(p_candidate uuid, p_module uuid)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare
  v_total int; v_done int; v_req int; v_req_passed int; v_units int; v_done_units int;
begin
  if not public.is_staff() and p_candidate is distinct from public.current_candidate_id() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select count(*) into v_total from public.lessons where module_id = p_module and is_published;
  select count(*) into v_done from public.lessons l
    where l.module_id = p_module and l.is_published and public.is_lesson_complete(p_candidate, l.id);

  select count(*) into v_req from public.module_assessments
    where module_id = p_module and coalesce(is_required,true);
  select count(*) into v_req_passed from public.module_assessments ma
    where ma.module_id = p_module and coalesce(ma.is_required,true)
      and exists (select 1 from public.candidate_assessment_attempts a
                  where a.assessment_id = ma.id and a.candidate_id = p_candidate and a.passed);

  v_units      := v_total + v_req;
  v_done_units := v_done  + v_req_passed;

  return jsonb_build_object(
    'module_id', p_module,
    'unlocked', public.is_module_unlocked(p_candidate, p_module),
    'total_lessons', v_total,
    'completed_lessons', v_done,
    'required_assessments', v_req,
    'assessments_passed', v_req_passed,
    'has_assessment', v_req > 0,
    'assessment_passed', (v_req > 0 and v_req_passed >= v_req),
    'complete', public.is_module_complete(p_candidate, p_module),
    'percent', case when v_units > 0 then round(100.0 * v_done_units / v_units) else 0 end
  );
end;
$$;

-- ===========================================================================
-- B. CERTIFICATION TRACKS + REUSABLE COURSES
-- ===========================================================================
create table public.certification_tracks (
  id           uuid primary key default gen_random_uuid(),
  name         text not null,
  slug         text not null unique,
  description  text,
  is_published boolean not null default false,
  created_by   uuid references public.profiles (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index idx_tracks_published on public.certification_tracks (is_published);

-- Reusable courses: the SAME course may belong to many tracks.
create table public.track_courses (
  id            uuid primary key default gen_random_uuid(),
  track_id      uuid not null references public.certification_tracks (id) on delete cascade,
  course_id     uuid not null references public.courses (id)              on delete cascade,
  display_order integer not null default 0,
  is_required   boolean not null default true,
  created_at    timestamptz not null default now(),
  unique (track_id, course_id)
);
create index idx_track_courses_track  on public.track_courses (track_id, display_order);
create index idx_track_courses_course on public.track_courses (course_id);

create table public.track_enrollments (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id)            on delete cascade,
  track_id     uuid not null references public.certification_tracks (id)  on delete cascade,
  version_id   uuid,                                  -- FK added after curriculum_versions exists
  status       public.track_enrollment_status not null default 'enrolled',
  enrolled_at  timestamptz not null default now(),
  completed_at timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (candidate_id, track_id)
);
create index idx_track_enrollments_candidate on public.track_enrollments (candidate_id);
create index idx_track_enrollments_track     on public.track_enrollments (track_id);
create index idx_track_enrollments_version   on public.track_enrollments (version_id);

-- ===========================================================================
-- C. CURRICULUM VERSIONING
-- ===========================================================================
create table public.curriculum_versions (
  id            uuid primary key default gen_random_uuid(),
  track_id      uuid not null references public.certification_tracks (id) on delete cascade,
  version_label text not null,
  status        public.curriculum_status not null default 'draft',
  notes         text,
  published_at  timestamptz,
  created_by    uuid references public.profiles (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (track_id, version_label)
);
create index idx_curriculum_versions_track  on public.curriculum_versions (track_id);
create index idx_curriculum_versions_status on public.curriculum_versions (status);

-- Immutable course set captured by a version (point-in-time curriculum).
create table public.curriculum_version_courses (
  id            uuid primary key default gen_random_uuid(),
  version_id    uuid not null references public.curriculum_versions (id) on delete cascade,
  course_id     uuid not null references public.courses (id)             on delete cascade,
  display_order integer not null default 0,
  is_required   boolean not null default true,
  created_at    timestamptz not null default now(),
  unique (version_id, course_id)
);
create index idx_cvc_version on public.curriculum_version_courses (version_id, display_order);
create index idx_cvc_course  on public.curriculum_version_courses (course_id);

-- now that curriculum_versions exists, wire the enrollment FK
alter table public.track_enrollments
  add constraint track_enrollments_version_fk
  foreign key (version_id) references public.curriculum_versions (id) on delete set null;

-- Lesson content snapshots (future-ready rollback / A-B, no existing change).
create table public.lesson_content_versions (
  id             uuid primary key default gen_random_uuid(),
  lesson_id      uuid not null references public.lessons (id) on delete cascade,
  version_label  text not null,
  blocks_snapshot jsonb not null default '[]'::jsonb,   -- snapshot of lesson_content_blocks
  created_by     uuid references public.profiles (id) on delete set null,
  created_at     timestamptz not null default now(),
  unique (lesson_id, version_label)
);
create index idx_lesson_content_versions_lesson on public.lesson_content_versions (lesson_id);

-- ===========================================================================
-- D. AI TUTORING (future-ready; schema only)
-- ===========================================================================
create table public.ai_tutor_sessions (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id) on delete cascade,
  course_id    uuid references public.courses (id) on delete set null,
  lesson_id    uuid references public.lessons (id) on delete set null,
  model        text,
  status       text not null default 'open',
  metadata     jsonb not null default '{}'::jsonb,
  started_at   timestamptz not null default now(),
  ended_at     timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index idx_tutor_sessions_candidate on public.ai_tutor_sessions (candidate_id);
create index idx_tutor_sessions_course    on public.ai_tutor_sessions (course_id);
create index idx_tutor_sessions_lesson    on public.ai_tutor_sessions (lesson_id);

create table public.ai_tutor_messages (
  id          uuid primary key default gen_random_uuid(),
  session_id  uuid not null references public.ai_tutor_sessions (id) on delete cascade,
  role        public.tutor_role not null,
  content     text not null,
  token_count integer check (token_count >= 0),
  created_at  timestamptz not null default now()
);
create index idx_tutor_messages_session on public.ai_tutor_messages (session_id, created_at);

-- ===========================================================================
-- E. ANALYTICS (append-only event stream; future-ready)
--    Content ids are plain uuids (no FK) so events survive content deletion —
--    standard for analytics. candidate_id keeps an FK for ownership/RLS.
-- ===========================================================================
create table public.learning_events (
  id            uuid primary key default gen_random_uuid(),
  candidate_id  uuid references public.candidates (id) on delete set null,
  event_type    text not null,
  course_id     uuid,
  module_id     uuid,
  lesson_id     uuid,
  assessment_id uuid,
  metadata      jsonb not null default '{}'::jsonb,
  occurred_at   timestamptz not null default now(),
  created_at    timestamptz not null default now()
);
create index idx_learning_events_type      on public.learning_events (event_type);
create index idx_learning_events_candidate on public.learning_events (candidate_id);
create index idx_learning_events_occurred  on public.learning_events (occurred_at);
create index idx_learning_events_course    on public.learning_events (course_id);
-- (Partition by occurred_at / add rollup materialized views when volume warrants.)

-- ===========================================================================
-- F. updated_at + audit triggers
-- ===========================================================================
create trigger trg_tracks_updated_at before update on public.certification_tracks
  for each row execute function public.set_updated_at();
create trigger trg_track_enrollments_updated_at before update on public.track_enrollments
  for each row execute function public.set_updated_at();
create trigger trg_curriculum_versions_updated_at before update on public.curriculum_versions
  for each row execute function public.set_updated_at();
create trigger trg_tutor_sessions_updated_at before update on public.ai_tutor_sessions
  for each row execute function public.set_updated_at();

-- Audit the structural/config tables. High-volume streams (ai_tutor_messages,
-- learning_events) are intentionally NOT audited (they are themselves the log).
create trigger trg_audit_tracks after insert or update or delete on public.certification_tracks
  for each row execute function public.audit_trigger();
create trigger trg_audit_track_courses after insert or update or delete on public.track_courses
  for each row execute function public.audit_trigger();
create trigger trg_audit_track_enrollments after insert or update or delete on public.track_enrollments
  for each row execute function public.audit_trigger();
create trigger trg_audit_curriculum_versions after insert or update or delete on public.curriculum_versions
  for each row execute function public.audit_trigger();
create trigger trg_audit_cvc after insert or update or delete on public.curriculum_version_courses
  for each row execute function public.audit_trigger();
create trigger trg_audit_lesson_content_versions after insert or update or delete on public.lesson_content_versions
  for each row execute function public.audit_trigger();
create trigger trg_audit_tutor_sessions after insert or update or delete on public.ai_tutor_sessions
  for each row execute function public.audit_trigger();

-- ===========================================================================
-- G. Visibility helpers (SECURITY DEFINER)
-- ===========================================================================
create or replace function public.track_is_published(p_track uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select coalesce((select is_published from public.certification_tracks where id = p_track), false) $$;

create or replace function public.version_is_published(p_version uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select coalesce((select status = 'published' from public.curriculum_versions where id = p_version), false) $$;

create or replace function public.tutor_session_owned(p_session uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.ai_tutor_sessions
                     where id = p_session and candidate_id = public.current_candidate_id()) $$;

-- ===========================================================================
-- H. ROW-LEVEL SECURITY (staff CRUD; candidate own/published-read; clients none)
-- ===========================================================================
alter table public.certification_tracks        enable row level security;
alter table public.track_courses                enable row level security;
alter table public.track_enrollments            enable row level security;
alter table public.curriculum_versions          enable row level security;
alter table public.curriculum_version_courses   enable row level security;
alter table public.lesson_content_versions      enable row level security;
alter table public.ai_tutor_sessions            enable row level security;
alter table public.ai_tutor_messages            enable row level security;
alter table public.learning_events              enable row level security;

-- tracks + composition: staff all; candidates read published
create policy "tracks: staff all" on public.certification_tracks for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "tracks: candidate read published" on public.certification_tracks for select to authenticated
  using (public.is_candidate() and is_published);

create policy "track_courses: staff all" on public.track_courses for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "track_courses: candidate read published" on public.track_courses for select to authenticated
  using (public.is_candidate() and public.track_is_published(track_id));

create policy "version_courses: staff all" on public.curriculum_version_courses for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "version_courses: candidate read published" on public.curriculum_version_courses for select to authenticated
  using (public.is_candidate() and public.version_is_published(version_id));

create policy "curriculum_versions: staff all" on public.curriculum_versions for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "curriculum_versions: candidate read published" on public.curriculum_versions for select to authenticated
  using (public.is_candidate() and status = 'published');

-- track enrollments: staff all; candidate own (read + self-enroll + update)
create policy "track_enrollments: staff all" on public.track_enrollments for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "track_enrollments: own read" on public.track_enrollments for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "track_enrollments: own insert" on public.track_enrollments for insert to authenticated
  with check (candidate_id = public.current_candidate_id());
create policy "track_enrollments: own update" on public.track_enrollments for update to authenticated
  using (candidate_id = public.current_candidate_id())
  with check (candidate_id = public.current_candidate_id());

-- lesson content versions: staff only (authoring history); candidates/clients none
create policy "lesson_content_versions: staff all" on public.lesson_content_versions for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- AI tutor: staff all; candidate own
create policy "tutor_sessions: staff all" on public.ai_tutor_sessions for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "tutor_sessions: own read" on public.ai_tutor_sessions for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "tutor_sessions: own insert" on public.ai_tutor_sessions for insert to authenticated
  with check (candidate_id = public.current_candidate_id());
create policy "tutor_sessions: own update" on public.ai_tutor_sessions for update to authenticated
  using (candidate_id = public.current_candidate_id())
  with check (candidate_id = public.current_candidate_id());

create policy "tutor_messages: staff all" on public.ai_tutor_messages for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "tutor_messages: own read" on public.ai_tutor_messages for select to authenticated
  using (public.tutor_session_owned(session_id));
create policy "tutor_messages: own insert" on public.ai_tutor_messages for insert to authenticated
  with check (public.tutor_session_owned(session_id));

-- learning events: staff read all; candidate read/insert own; clients none
create policy "learning_events: staff all" on public.learning_events for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "learning_events: own read" on public.learning_events for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "learning_events: own insert" on public.learning_events for insert to authenticated
  with check (candidate_id = public.current_candidate_id());

-- ============================================================================
-- End of learning architecture extension
-- ============================================================================
