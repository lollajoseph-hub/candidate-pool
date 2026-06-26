-- ============================================================================
-- VetPod — Candidate Learning Platform (ADDITIVE migration)
-- Run LAST: after vetpod_schema.sql, vetpod_candidate_pool.sql,
--           vetpod_match_function.sql, vetpod_final_backend_patch.sql.
--
-- Adds the learning hierarchy on top of the existing `courses` table:
--   course -> course_modules -> lessons -> lesson_content_blocks
--          -> module_assessments -> assessment_questions -> assessment_options
--   candidate progress: lesson_progress, candidate_assessment_attempts,
--                       candidate_question_answers
--
-- Design: block-based lesson content (JSONB) so new content types never need a
-- migration. Media blocks reference EXISTING Supabase Storage (no new buckets).
-- Reuses existing helpers: set_updated_at(), audit_trigger(), is_staff(),
-- is_admin(), current_candidate_id().
-- NOTHING existing is modified, removed, or renamed.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 0. New enum (bounded) + is_candidate() helper
-- ---------------------------------------------------------------------------
do $$ begin
  if not exists (select 1 from pg_type where typname='question_type') then
    create type public.question_type as enum
      ('multiple_choice','multiple_select','true_false','scenario','short_answer');
  end if;
end $$;

-- block_type is intentionally TEXT (not an enum) so future block types require
-- NO migration. Frontend renders purely from block_type + content JSONB.

create or replace function public.is_candidate()
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.profiles
                     where id = auth.uid() and role = 'candidate') $$;

-- ===========================================================================
-- 1. COURSE_MODULES
-- ===========================================================================
create table public.course_modules (
  id                         uuid primary key default gen_random_uuid(),
  course_id                  uuid not null references public.courses (id) on delete cascade,
  title                      text not null,
  description                text,
  display_order              integer not null default 0,
  estimated_duration_minutes integer check (estimated_duration_minutes >= 0),
  is_published               boolean not null default false,
  created_at                 timestamptz not null default now(),
  updated_at                 timestamptz not null default now()
);
create index idx_course_modules_course on public.course_modules (course_id);
create index idx_course_modules_order  on public.course_modules (course_id, display_order);
create index idx_course_modules_pub    on public.course_modules (course_id) where is_published;

-- ===========================================================================
-- 2. LESSONS (metadata only; content lives in lesson_content_blocks)
-- ===========================================================================
create table public.lessons (
  id                uuid primary key default gen_random_uuid(),
  module_id         uuid not null references public.course_modules (id) on delete cascade,
  title             text not null,
  description       text,
  display_order     integer not null default 0,
  estimated_minutes integer check (estimated_minutes >= 0),
  is_published      boolean not null default false,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
create index idx_lessons_module on public.lessons (module_id);
create index idx_lessons_order  on public.lessons (module_id, display_order);

-- ===========================================================================
-- 3. LESSON_CONTENT_BLOCKS (ordered, block-based, JSONB)
--    block_type examples: text, heading, image, video, pdf, download,
--    checklist, quote, callout, divider, table, embed, code, ... (extensible).
--    Media blocks store Storage references, e.g.
--      {"bucket":"course-assets","path":"<course>/<file>","caption":"..."}
-- ===========================================================================
create table public.lesson_content_blocks (
  id            uuid primary key default gen_random_uuid(),
  lesson_id     uuid not null references public.lessons (id) on delete cascade,
  block_type    text not null,
  display_order integer not null default 0,
  content       jsonb not null default '{}'::jsonb,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index idx_blocks_lesson on public.lesson_content_blocks (lesson_id);
create index idx_blocks_order  on public.lesson_content_blocks (lesson_id, display_order);

-- ===========================================================================
-- 4. LESSON_PROGRESS (one row per candidate per lesson; supports resume)
-- ===========================================================================
create table public.lesson_progress (
  id                 uuid primary key default gen_random_uuid(),
  candidate_id       uuid not null references public.candidates (id) on delete cascade,
  lesson_id          uuid not null references public.lessons (id)    on delete cascade,
  completed          boolean not null default false,
  completed_at       timestamptz,
  time_spent_seconds integer not null default 0 check (time_spent_seconds >= 0),
  last_position      jsonb not null default '{}'::jsonb,   -- resume marker (block idx, video secs, ...)
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  unique (candidate_id, lesson_id)
);
create index idx_lesson_progress_candidate on public.lesson_progress (candidate_id);
create index idx_lesson_progress_lesson    on public.lesson_progress (lesson_id);

-- ===========================================================================
-- 5. MODULE_ASSESSMENTS (one per module)
-- ===========================================================================
create table public.module_assessments (
  id                  uuid primary key default gen_random_uuid(),
  module_id           uuid not null unique references public.course_modules (id) on delete cascade,
  title               text not null,
  passing_score       numeric(5,2) not null default 70 check (passing_score between 0 and 100),
  time_limit_minutes  integer check (time_limit_minutes >= 0),
  max_attempts        integer not null default 2 check (max_attempts > 0),
  randomize_questions boolean not null default false,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
create index idx_module_assessments_module on public.module_assessments (module_id);

-- ===========================================================================
-- 6. ASSESSMENT_QUESTIONS
-- ===========================================================================
create table public.assessment_questions (
  id            uuid primary key default gen_random_uuid(),
  assessment_id uuid not null references public.module_assessments (id) on delete cascade,
  question      text not null,
  question_type public.question_type not null,
  display_order integer not null default 0,
  points        numeric(6,2) not null default 1 check (points >= 0),
  explanation   text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index idx_questions_assessment on public.assessment_questions (assessment_id);
create index idx_questions_order      on public.assessment_questions (assessment_id, display_order);

-- ===========================================================================
-- 7. ASSESSMENT_OPTIONS (unlimited per question)
-- ===========================================================================
create table public.assessment_options (
  id            uuid primary key default gen_random_uuid(),
  question_id   uuid not null references public.assessment_questions (id) on delete cascade,
  option_text   text not null,
  display_order integer not null default 0,
  is_correct    boolean not null default false,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index idx_options_question on public.assessment_options (question_id);

-- ===========================================================================
-- 8. CANDIDATE_ASSESSMENT_ATTEMPTS (retries; max_attempts enforced)
-- ===========================================================================
create table public.candidate_assessment_attempts (
  id             uuid primary key default gen_random_uuid(),
  candidate_id   uuid not null references public.candidates (id)          on delete cascade,
  assessment_id  uuid not null references public.module_assessments (id)  on delete cascade,
  attempt_number integer not null check (attempt_number > 0),
  score          numeric(5,2) check (score between 0 and 100),
  passed         boolean not null default false,
  started_at     timestamptz not null default now(),
  submitted_at   timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  unique (candidate_id, assessment_id, attempt_number)
);
create index idx_attempts_candidate  on public.candidate_assessment_attempts (candidate_id);
create index idx_attempts_assessment on public.candidate_assessment_attempts (assessment_id);

-- ===========================================================================
-- 9. CANDIDATE_QUESTION_ANSWERS (every submitted answer)
-- ===========================================================================
create table public.candidate_question_answers (
  id                 uuid primary key default gen_random_uuid(),
  attempt_id         uuid not null references public.candidate_assessment_attempts (id) on delete cascade,
  question_id        uuid not null references public.assessment_questions (id)          on delete cascade,
  selected_option_id uuid references public.assessment_options (id)                     on delete set null,
  text_answer        text,
  is_correct         boolean,
  points_awarded     numeric(6,2),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  unique (attempt_id, question_id, selected_option_id)
);
create index idx_answers_attempt  on public.candidate_question_answers (attempt_id);
create index idx_answers_question on public.candidate_question_answers (question_id);
create index idx_answers_option   on public.candidate_question_answers (selected_option_id);

-- ===========================================================================
-- 10. updated_at triggers
-- ===========================================================================
create trigger trg_course_modules_updated_at before update on public.course_modules
  for each row execute function public.set_updated_at();
create trigger trg_lessons_updated_at before update on public.lessons
  for each row execute function public.set_updated_at();
create trigger trg_blocks_updated_at before update on public.lesson_content_blocks
  for each row execute function public.set_updated_at();
create trigger trg_lesson_progress_updated_at before update on public.lesson_progress
  for each row execute function public.set_updated_at();
create trigger trg_module_assessments_updated_at before update on public.module_assessments
  for each row execute function public.set_updated_at();
create trigger trg_questions_updated_at before update on public.assessment_questions
  for each row execute function public.set_updated_at();
create trigger trg_options_updated_at before update on public.assessment_options
  for each row execute function public.set_updated_at();
create trigger trg_attempts_updated_at before update on public.candidate_assessment_attempts
  for each row execute function public.set_updated_at();
create trigger trg_answers_updated_at before update on public.candidate_question_answers
  for each row execute function public.set_updated_at();

-- set completed_at automatically when a lesson is marked complete
create or replace function public.set_lesson_completed_at()
returns trigger language plpgsql as $$
begin
  if new.completed and new.completed_at is null then new.completed_at := now(); end if;
  if not new.completed then new.completed_at := null; end if;
  return new;
end;
$$;
create trigger trg_lesson_progress_completed_at
  before insert or update on public.lesson_progress
  for each row execute function public.set_lesson_completed_at();

-- ===========================================================================
-- 11. AUDIT (integrate into existing audit_logs via shared audit_trigger)
-- ===========================================================================
create trigger trg_audit_course_modules after insert or update or delete on public.course_modules
  for each row execute function public.audit_trigger();
create trigger trg_audit_lessons after insert or update or delete on public.lessons
  for each row execute function public.audit_trigger();
create trigger trg_audit_blocks after insert or update or delete on public.lesson_content_blocks
  for each row execute function public.audit_trigger();
create trigger trg_audit_lesson_progress after insert or update or delete on public.lesson_progress
  for each row execute function public.audit_trigger();
create trigger trg_audit_module_assessments after insert or update or delete on public.module_assessments
  for each row execute function public.audit_trigger();
create trigger trg_audit_questions after insert or update or delete on public.assessment_questions
  for each row execute function public.audit_trigger();
create trigger trg_audit_options after insert or update or delete on public.assessment_options
  for each row execute function public.audit_trigger();
create trigger trg_audit_attempts after insert or update or delete on public.candidate_assessment_attempts
  for each row execute function public.audit_trigger();
create trigger trg_audit_answers after insert or update or delete on public.candidate_question_answers
  for each row execute function public.audit_trigger();

-- ===========================================================================
-- 12. PUBLISH / VISIBILITY + COMPLETION HELPERS (SECURITY DEFINER)
-- ===========================================================================
create or replace function public.module_is_published(p_module uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select coalesce((select is_published from public.course_modules where id = p_module), false) $$;

create or replace function public.lesson_is_published(p_lesson uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select coalesce((select l.is_published and m.is_published
                   from public.lessons l join public.course_modules m on m.id = l.module_id
                   where l.id = p_lesson), false)
$$;

create or replace function public.assessment_is_visible(p_assessment uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select coalesce((select m.is_published
                   from public.module_assessments a join public.course_modules m on m.id = a.module_id
                   where a.id = p_assessment), false)
$$;

create or replace function public.question_is_visible(p_question uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select coalesce((select m.is_published
                   from public.assessment_questions q
                   join public.module_assessments a on a.id = q.assessment_id
                   join public.course_modules m on m.id = a.module_id
                   where q.id = p_question), false)
$$;

-- Completion logic (computed, never stored).
create or replace function public.is_lesson_complete(p_candidate uuid, p_lesson uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (select 1 from public.lesson_progress
                 where candidate_id = p_candidate and lesson_id = p_lesson and completed)
$$;

create or replace function public.is_module_complete(p_candidate uuid, p_module uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select
    -- every PUBLISHED lesson in the module is completed
    not exists (
      select 1 from public.lessons l
      where l.module_id = p_module and l.is_published
        and not exists (select 1 from public.lesson_progress lp
                        where lp.candidate_id = p_candidate and lp.lesson_id = l.id and lp.completed)
    )
    and
    -- module assessment passed (if the module has one)
    (
      not exists (select 1 from public.module_assessments ma where ma.module_id = p_module)
      or exists (select 1 from public.module_assessments ma
                 join public.candidate_assessment_attempts a on a.assessment_id = ma.id
                 where ma.module_id = p_module and a.candidate_id = p_candidate and a.passed)
    )
$$;

-- ===========================================================================
-- 13. SERVER-SIDE GRADING (candidates can never self-grade)
-- ===========================================================================
-- Strip any client-supplied is_correct/points unless set by the grader or staff.
create or replace function public.guard_answer_grading()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('vetpod.grading', true), '') <> 'on' and not public.is_staff() then
    new.is_correct     := null;
    new.points_awarded := null;
  end if;
  return new;
end;
$$;
create trigger trg_answers_guard_grading
  before insert or update on public.candidate_question_answers
  for each row execute function public.guard_answer_grading();

-- Grade an attempt: option-based questions auto-graded; text/scenario left for
-- manual/AI grading. Sets per-answer is_correct/points + attempt score/passed.
create or replace function public.grade_assessment_attempt(p_attempt uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_assessment uuid; v_pass numeric; v_total numeric := 0; v_got numeric := 0;
  q record; v_correct boolean;
begin
  select assessment_id into v_assessment from public.candidate_assessment_attempts where id = p_attempt;
  if v_assessment is null then return; end if;
  select passing_score into v_pass from public.module_assessments where id = v_assessment;

  perform set_config('vetpod.grading', 'on', true);

  for q in select id, question_type, points from public.assessment_questions where assessment_id = v_assessment loop
    if q.question_type in ('multiple_choice','true_false') then
      v_total := v_total + q.points;
      v_correct := exists (
        select 1 from public.candidate_question_answers cqa
        join public.assessment_options o on o.id = cqa.selected_option_id
        where cqa.attempt_id = p_attempt and cqa.question_id = q.id and o.is_correct);
      update public.candidate_question_answers
        set is_correct = v_correct, points_awarded = case when v_correct then q.points else 0 end
        where attempt_id = p_attempt and question_id = q.id;
      if v_correct then v_got := v_got + q.points; end if;

    elsif q.question_type = 'multiple_select' then
      v_total := v_total + q.points;
      -- fully correct: no wrong option selected, no correct option missed, at least one selected
      v_correct := (
        not exists (select 1 from public.candidate_question_answers cqa
                    join public.assessment_options o on o.id = cqa.selected_option_id
                    where cqa.attempt_id = p_attempt and cqa.question_id = q.id and not o.is_correct)
        and not exists (select 1 from public.assessment_options o
                        where o.question_id = q.id and o.is_correct
                          and not exists (select 1 from public.candidate_question_answers cqa
                                          where cqa.attempt_id = p_attempt and cqa.question_id = q.id
                                            and cqa.selected_option_id = o.id))
        and exists (select 1 from public.candidate_question_answers cqa
                    where cqa.attempt_id = p_attempt and cqa.question_id = q.id and cqa.selected_option_id is not null)
      );
      update public.candidate_question_answers
        set is_correct = v_correct, points_awarded = case when v_correct then q.points else 0 end
        where attempt_id = p_attempt and question_id = q.id;
      if v_correct then v_got := v_got + q.points; end if;
    else
      -- short_answer / scenario: manual/AI grading; leave is_correct/points null
      null;
    end if;
  end loop;

  update public.candidate_assessment_attempts
    set score  = case when v_total > 0 then round(100 * v_got / v_total, 2) else null end,
        passed = case when v_total > 0 then (100 * v_got / v_total) >= coalesce(v_pass,70) else false end
    where id = p_attempt;
end;
$$;

-- Auto-grade when an attempt is submitted.
create or replace function public.on_assessment_submitted()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.submitted_at is not null and (old.submitted_at is null) then
    perform public.grade_assessment_attempt(new.id);
  end if;
  return new;
end;
$$;
create trigger trg_assessment_submitted
  after update of submitted_at on public.candidate_assessment_attempts
  for each row execute function public.on_assessment_submitted();

-- Enforce max_attempts + auto-number attempt_number.
create or replace function public.enforce_assessment_attempt_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare existing integer; v_max integer;
begin
  select count(*) into existing from public.candidate_assessment_attempts
   where candidate_id = new.candidate_id and assessment_id = new.assessment_id;
  select max_attempts into v_max from public.module_assessments where id = new.assessment_id;
  if existing >= coalesce(v_max, 2) then
    raise exception 'Maximum of % assessment attempts reached', coalesce(v_max,2)
      using errcode = 'check_violation';
  end if;
  if new.attempt_number is null or new.attempt_number = 0 then
    new.attempt_number := existing + 1;
  end if;
  return new;
end;
$$;
create trigger trg_assessment_attempt_limit
  before insert on public.candidate_assessment_attempts
  for each row execute function public.enforce_assessment_attempt_limit();

-- ===========================================================================
-- 14. ROW-LEVEL SECURITY
--   Staff (recruiter/admin): full CRUD on everything.
--   Candidates: read PUBLISHED content; read/write only their OWN progress,
--               attempts and answers. (Sanitized views hide answer keys.)
--   Clients: NO access whatsoever (no policy + not staff + not candidate).
-- ===========================================================================
alter table public.course_modules                enable row level security;
alter table public.lessons                       enable row level security;
alter table public.lesson_content_blocks         enable row level security;
alter table public.lesson_progress               enable row level security;
alter table public.module_assessments            enable row level security;
alter table public.assessment_questions          enable row level security;
alter table public.assessment_options            enable row level security;
alter table public.candidate_assessment_attempts enable row level security;
alter table public.candidate_question_answers    enable row level security;

-- ---- content: staff CRUD; candidates read published ----
create policy "modules: staff all" on public.course_modules for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "modules: candidate read published" on public.course_modules for select to authenticated
  using (public.is_candidate() and is_published);

create policy "lessons: staff all" on public.lessons for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "lessons: candidate read published" on public.lessons for select to authenticated
  using (public.is_candidate() and is_published and public.module_is_published(module_id));

create policy "blocks: staff all" on public.lesson_content_blocks for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "blocks: candidate read published" on public.lesson_content_blocks for select to authenticated
  using (public.is_candidate() and public.lesson_is_published(lesson_id));

create policy "assessments: staff all" on public.module_assessments for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "assessments: candidate read published" on public.module_assessments for select to authenticated
  using (public.is_candidate() and public.module_is_published(module_id));

-- questions & options: staff-only at table level (answer keys live here).
-- Candidates read them ONLY through the sanitized views below.
create policy "questions: staff all" on public.assessment_questions for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "options: staff all" on public.assessment_options for all to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---- progress / attempts / answers: candidate own; staff all ----
create policy "lesson_progress: staff all" on public.lesson_progress for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "lesson_progress: own read" on public.lesson_progress for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "lesson_progress: own insert" on public.lesson_progress for insert to authenticated
  with check (candidate_id = public.current_candidate_id());
create policy "lesson_progress: own update" on public.lesson_progress for update to authenticated
  using (candidate_id = public.current_candidate_id())
  with check (candidate_id = public.current_candidate_id());

create policy "attempts: staff all" on public.candidate_assessment_attempts for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "attempts: own read" on public.candidate_assessment_attempts for select to authenticated
  using (candidate_id = public.current_candidate_id());
create policy "attempts: own insert" on public.candidate_assessment_attempts for insert to authenticated
  with check (candidate_id = public.current_candidate_id());
create policy "attempts: own update" on public.candidate_assessment_attempts for update to authenticated
  using (candidate_id = public.current_candidate_id())
  with check (candidate_id = public.current_candidate_id());

create policy "answers: staff all" on public.candidate_question_answers for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "answers: own read" on public.candidate_question_answers for select to authenticated
  using (exists (select 1 from public.candidate_assessment_attempts a
                 where a.id = attempt_id and a.candidate_id = public.current_candidate_id()));
create policy "answers: own insert" on public.candidate_question_answers for insert to authenticated
  with check (exists (select 1 from public.candidate_assessment_attempts a
                      where a.id = attempt_id and a.candidate_id = public.current_candidate_id()));
create policy "answers: own update" on public.candidate_question_answers for update to authenticated
  using (exists (select 1 from public.candidate_assessment_attempts a
                 where a.id = attempt_id and a.candidate_id = public.current_candidate_id()))
  with check (exists (select 1 from public.candidate_assessment_attempts a
                      where a.id = attempt_id and a.candidate_id = public.current_candidate_id()));

-- ===========================================================================
-- 15. SANITIZED CANDIDATE-FACING QUESTION/OPTION VIEWS
--     Hide answer keys: no is_correct, no explanation. Clients excluded
--     (not staff, no candidate row). Definer views bypass the staff-only RLS
--     on the base tables to expose only the safe columns.
-- ===========================================================================
create or replace view public.assessment_questions_public as
select q.id, q.assessment_id, q.question, q.question_type, q.display_order, q.points
from public.assessment_questions q
where public.is_staff() or (public.is_candidate() and public.question_is_visible(q.id));
revoke all on public.assessment_questions_public from anon;
grant select on public.assessment_questions_public to authenticated;

create or replace view public.assessment_options_public as
select o.id, o.question_id, o.option_text, o.display_order
from public.assessment_options o
where public.is_staff() or (public.is_candidate() and public.question_is_visible(o.question_id));
revoke all on public.assessment_options_public from anon;
grant select on public.assessment_options_public to authenticated;

-- ============================================================================
-- End of learning platform migration
-- ============================================================================
