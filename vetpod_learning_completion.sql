-- ============================================================================
-- VetPod — Learning Completion & Graduation Workflow (ADDITIVE migration)
-- Run LAST: after vetpod_schema.sql, vetpod_candidate_pool.sql,
--           vetpod_match_function.sql, vetpod_final_backend_patch.sql,
--           vetpod_learning_platform.sql.
--
-- Adds, WITHOUT modifying any existing table:
--   * Sequential module unlocking (module N unlocks after N-1 is complete)
--   * A course-level FINAL assessment (a designated module that unlocks only
--     after every other module is complete)
--   * Roleplay gating (unlocked only after the final assessment is passed)
--   * Module + overall course progress (computed via helper functions)
--   * Automatic graduation -> sets candidates.status = 'training_completed'
--   * Future-ready certificates (table only; no certificate is generated)
--
-- Security model preserved: RLS on every new table, audit logging via the
-- shared audit_trigger(), SECURITY DEFINER helpers, additive-only.
-- Reuses existing: is_module_complete(), is_staff(), is_candidate(),
-- current_candidate_id(), set_updated_at(), audit_trigger(), notifications.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 0. Enum
-- ---------------------------------------------------------------------------
do $$ begin
  if not exists (select 1 from pg_type where typname='certificate_status') then
    create type public.certificate_status as enum ('pending','issued','revoked');
  end if;
end $$;

-- ===========================================================================
-- 1. COURSE_COMPLETION_CONFIG (per-course graduation requirements)
--    Missing row => defaults (final required, roleplay required, certs enabled).
-- ===========================================================================
create table public.course_completion_config (
  course_id           uuid primary key references public.courses (id) on delete cascade,
  requires_final      boolean not null default true,
  requires_roleplay   boolean not null default true,
  certificate_enabled boolean not null default true,
  certificate_template text,                       -- future-ready (e.g. template key)
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

-- ===========================================================================
-- 2. COURSE_FINAL_ASSESSMENT (designates the module that is the course final)
--    Reuses module_assessments/questions/options/attempts for the final exam.
-- ===========================================================================
create table public.course_final_assessment (
  id         uuid primary key default gen_random_uuid(),
  course_id  uuid not null unique references public.courses (id)        on delete cascade,
  module_id  uuid not null unique references public.course_modules (id) on delete cascade,
  created_at timestamptz not null default now()
);
create index idx_course_final_assessment_module on public.course_final_assessment (module_id);

-- ===========================================================================
-- 3. CERTIFICATES (future-ready; no artifact generated here)
-- ===========================================================================
create table public.certificates (
  id              uuid primary key default gen_random_uuid(),
  candidate_id    uuid not null references public.candidates (id) on delete cascade,
  course_id       uuid not null references public.courses (id)    on delete cascade,
  status          public.certificate_status not null default 'pending',
  certificate_url text,                            -- populated later by a generator
  issued_at       timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (candidate_id, course_id)
);
create index idx_certificates_candidate on public.certificates (candidate_id);
create index idx_certificates_course    on public.certificates (course_id);
create index idx_certificates_status    on public.certificates (status);

-- ===========================================================================
-- 4. COURSE_GRADUATIONS (graduation event log; ensures idempotency)
-- ===========================================================================
create table public.course_graduations (
  id           uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references public.candidates (id) on delete cascade,
  course_id    uuid not null references public.courses (id)    on delete cascade,
  graduated_at timestamptz not null default now(),
  created_at   timestamptz not null default now(),
  unique (candidate_id, course_id)
);
create index idx_course_graduations_candidate on public.course_graduations (candidate_id);
create index idx_course_graduations_course    on public.course_graduations (course_id);

-- ===========================================================================
-- 5. updated_at + audit triggers
-- ===========================================================================
create trigger trg_completion_config_updated_at before update on public.course_completion_config
  for each row execute function public.set_updated_at();
create trigger trg_certificates_updated_at before update on public.certificates
  for each row execute function public.set_updated_at();

create trigger trg_audit_completion_config after insert or update or delete on public.course_completion_config
  for each row execute function public.audit_trigger();
create trigger trg_audit_course_final_assessment after insert or update or delete on public.course_final_assessment
  for each row execute function public.audit_trigger();
create trigger trg_audit_certificates after insert or update or delete on public.certificates
  for each row execute function public.audit_trigger();
create trigger trg_audit_course_graduations after insert or update or delete on public.course_graduations
  for each row execute function public.audit_trigger();

-- ===========================================================================
-- 6. CORE HELPERS (SECURITY DEFINER)
-- ===========================================================================

-- All published modules in a course complete for this candidate?
create or replace function public.all_modules_complete(p_candidate uuid, p_course uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select not exists (
    select 1 from public.course_modules m
    where m.course_id = p_course and m.is_published
      and not public.is_module_complete(p_candidate, m.id)
  )
$$;

-- Is the course final assessment passed? (final = a designated module being complete)
create or replace function public.is_final_assessment_passed(p_candidate uuid, p_course uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select case
    when (select module_id from public.course_final_assessment where course_id = p_course) is null
      then true   -- no final configured => not a gate
    else public.is_module_complete(p_candidate,
            (select module_id from public.course_final_assessment where course_id = p_course))
  end
$$;

-- Sequential unlocking. The designated final module unlocks only after EVERY
-- other published module is complete; all others unlock when the previous
-- published (non-final) module is complete.
create or replace function public.is_module_unlocked(p_candidate uuid, p_module uuid)
returns boolean language plpgsql stable security definer set search_path = public
as $$
declare
  v_course uuid; v_order integer; v_final uuid; v_prev uuid;
begin
  select course_id, display_order into v_course, v_order
    from public.course_modules where id = p_module;
  if v_course is null then return false; end if;

  v_final := (select module_id from public.course_final_assessment where course_id = v_course);

  if v_final = p_module then
    -- final: all OTHER published modules must be complete
    return not exists (
      select 1 from public.course_modules m
      where m.course_id = v_course and m.is_published and m.id <> p_module
        and not public.is_module_complete(p_candidate, m.id));
  end if;

  -- regular: previous published, non-final module by (display_order, id)
  select id into v_prev
  from public.course_modules m
  where m.course_id = v_course and m.is_published and m.id <> p_module
    and (v_final is null or m.id <> v_final)
    and (m.display_order, m.id) < (v_order, p_module)
  order by m.display_order desc, m.id desc
  limit 1;

  if v_prev is null then return true; end if;          -- first module
  return public.is_module_complete(p_candidate, v_prev);
end;
$$;

-- Roleplay unlocked only after the final assessment is passed (when required).
create or replace function public.is_roleplay_unlocked(p_candidate uuid, p_course uuid)
returns boolean language plpgsql stable security definer set search_path = public
as $$
declare v_rf boolean;
begin
  v_rf := coalesce((select requires_final from public.course_completion_config where course_id = p_course), true);
  if v_rf then
    return public.is_final_assessment_passed(p_candidate, p_course);
  end if;
  return public.all_modules_complete(p_candidate, p_course);
end;
$$;

-- Graduation requirements satisfied?
create or replace function public.is_course_graduation_complete(p_candidate uuid, p_course uuid)
returns boolean language plpgsql stable security definer set search_path = public
as $$
declare v_rf boolean; v_rr boolean;
begin
  v_rf := coalesce((select requires_final    from public.course_completion_config where course_id = p_course), true);
  v_rr := coalesce((select requires_roleplay from public.course_completion_config where course_id = p_course), true);

  return public.all_modules_complete(p_candidate, p_course)
     and (not v_rf or public.is_final_assessment_passed(p_candidate, p_course))
     and (not v_rr or exists (select 1 from public.roleplay_sessions rp
                              where rp.candidate_id = p_candidate and rp.course_id = p_course
                                and rp.completed_at is not null));
end;
$$;

-- ===========================================================================
-- 7. PROGRESS (user-facing; guarded so candidates only see their OWN progress)
-- ===========================================================================
create or replace function public.module_progress(p_candidate uuid, p_module uuid)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare
  v_total int; v_done int; v_has_asmt boolean; v_passed boolean;
  v_units int; v_done_units int;
begin
  if not public.is_staff() and p_candidate is distinct from public.current_candidate_id() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select count(*) into v_total from public.lessons where module_id = p_module and is_published;
  select count(*) into v_done from public.lessons l
    where l.module_id = p_module and l.is_published
      and public.is_lesson_complete(p_candidate, l.id);

  v_has_asmt := exists (select 1 from public.module_assessments where module_id = p_module);
  v_passed := v_has_asmt and exists (
      select 1 from public.module_assessments ma
      join public.candidate_assessment_attempts a on a.assessment_id = ma.id
      where ma.module_id = p_module and a.candidate_id = p_candidate and a.passed);

  v_units      := v_total + (case when v_has_asmt then 1 else 0 end);
  v_done_units := v_done  + (case when v_passed   then 1 else 0 end);

  return jsonb_build_object(
    'module_id', p_module,
    'unlocked', public.is_module_unlocked(p_candidate, p_module),
    'total_lessons', v_total,
    'completed_lessons', v_done,
    'has_assessment', v_has_asmt,
    'assessment_passed', coalesce(v_passed,false),
    'complete', public.is_module_complete(p_candidate, p_module),
    'percent', case when v_units > 0 then round(100.0 * v_done_units / v_units) else 0 end
  );
end;
$$;

create or replace function public.course_progress(p_candidate uuid, p_course uuid)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare v_total int; v_done int;
begin
  if not public.is_staff() and p_candidate is distinct from public.current_candidate_id() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select count(*) into v_total from public.course_modules where course_id = p_course and is_published;
  select count(*) into v_done from public.course_modules m
    where m.course_id = p_course and m.is_published and public.is_module_complete(p_candidate, m.id);

  return jsonb_build_object(
    'course_id', p_course,
    'total_modules', v_total,
    'completed_modules', v_done,
    'percent', case when v_total > 0 then round(100.0 * v_done / v_total) else 0 end,
    'final_passed', public.is_final_assessment_passed(p_candidate, p_course),
    'roleplay_unlocked', public.is_roleplay_unlocked(p_candidate, p_course),
    'graduation_complete', public.is_course_graduation_complete(p_candidate, p_course),
    'graduated', exists (select 1 from public.course_graduations where candidate_id = p_candidate and course_id = p_course)
  );
end;
$$;

grant execute on function public.module_progress(uuid, uuid) to authenticated;
grant execute on function public.course_progress(uuid, uuid) to authenticated;

-- ===========================================================================
-- 8. AUTOMATIC GRADUATION
-- ===========================================================================
create or replace function public.process_graduation(p_candidate uuid, p_course uuid)
returns void language plpgsql security definer set search_path = public
as $$
declare v_ce boolean; v_profile uuid; v_title text; v_admin uuid;
begin
  if p_candidate is null or p_course is null then return; end if;
  if exists (select 1 from public.course_graduations where candidate_id = p_candidate and course_id = p_course) then
    return;  -- already graduated (idempotent)
  end if;
  if not public.is_course_graduation_complete(p_candidate, p_course) then
    return;
  end if;

  insert into public.course_graduations (candidate_id, course_id)
    values (p_candidate, p_course) on conflict do nothing;

  -- Automatic status update (never downgrade placed/inactive candidates).
  update public.candidates set status = 'training_completed'
   where id = p_candidate and status not in ('placed','inactive');

  -- Future-ready certificate: record a PENDING certificate (no artifact made).
  v_ce := coalesce((select certificate_enabled from public.course_completion_config where course_id = p_course), true);
  if v_ce then
    insert into public.certificates (candidate_id, course_id, status)
      values (p_candidate, p_course, 'pending')
      on conflict (candidate_id, course_id) do nothing;
  end if;

  -- Notify the candidate + every admin.
  select profile_id into v_profile from public.candidates where id = p_candidate;
  select title into v_title from public.courses where id = p_course;
  if v_profile is not null then
    insert into public.notifications (recipient_id, title, message, type)
    values (v_profile, 'Training complete',
            format('You have completed all graduation requirements for "%s".', coalesce(v_title,'your course')),
            'graduation');
  end if;
  for v_admin in select id from public.profiles where role = 'admin' loop
    insert into public.notifications (recipient_id, title, message, type)
    values (v_admin, 'Candidate graduated',
            format('A candidate completed graduation for "%s".', coalesce(v_title,'a course')),
            'admin_graduation');
  end loop;
end;
$$;

-- Graduation is re-checked whenever a requirement-affecting event happens.
create or replace function public.tg_grad_from_lesson()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_course uuid;
begin
  if new.completed then
    select m.course_id into v_course
      from public.lessons l join public.course_modules m on m.id = l.module_id
      where l.id = new.lesson_id;
    perform public.process_graduation(new.candidate_id, v_course);
  end if;
  return new;
end;
$$;
create trigger trg_grad_lesson
  after insert or update of completed on public.lesson_progress
  for each row execute function public.tg_grad_from_lesson();

create or replace function public.tg_grad_from_attempt()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_course uuid;
begin
  if new.passed then
    select m.course_id into v_course
      from public.module_assessments ma join public.course_modules m on m.id = ma.module_id
      where ma.id = new.assessment_id;
    perform public.process_graduation(new.candidate_id, v_course);
  end if;
  return new;
end;
$$;
create trigger trg_grad_attempt
  after insert or update of passed on public.candidate_assessment_attempts
  for each row execute function public.tg_grad_from_attempt();

create or replace function public.tg_grad_from_roleplay()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.completed_at is not null and new.course_id is not null then
    perform public.process_graduation(new.candidate_id, new.course_id);
  end if;
  return new;
end;
$$;
create trigger trg_grad_roleplay
  after insert or update of completed_at on public.roleplay_sessions
  for each row execute function public.tg_grad_from_roleplay();

-- ===========================================================================
-- 9. ENFORCEMENT — locked content cannot be started (staff/service bypass)
-- ===========================================================================
create or replace function public.enforce_module_unlocked_lesson()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_module uuid;
begin
  if auth.uid() is null or public.is_staff() then return new; end if;
  select module_id into v_module from public.lessons where id = new.lesson_id;
  if not public.is_module_unlocked(new.candidate_id, v_module) then
    raise exception 'This module is locked until the previous module is completed'
      using errcode = '42501';
  end if;
  return new;
end;
$$;
create trigger trg_enforce_unlock_lesson
  before insert on public.lesson_progress
  for each row execute function public.enforce_module_unlocked_lesson();

create or replace function public.enforce_module_unlocked_attempt()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_module uuid;
begin
  if auth.uid() is null or public.is_staff() then return new; end if;
  select module_id into v_module from public.module_assessments where id = new.assessment_id;
  if not public.is_module_unlocked(new.candidate_id, v_module) then
    raise exception 'This assessment is locked until the previous module is completed'
      using errcode = '42501';
  end if;
  return new;
end;
$$;
create trigger trg_enforce_unlock_attempt
  before insert on public.candidate_assessment_attempts
  for each row execute function public.enforce_module_unlocked_attempt();

create or replace function public.enforce_roleplay_unlocked()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.is_staff() then return new; end if;
  if new.course_id is not null and not public.is_roleplay_unlocked(new.candidate_id, new.course_id) then
    raise exception 'Roleplay is locked until the final assessment is passed'
      using errcode = '42501';
  end if;
  return new;
end;
$$;
create trigger trg_enforce_unlock_roleplay
  before insert on public.roleplay_sessions
  for each row execute function public.enforce_roleplay_unlocked();

-- ===========================================================================
-- 10. ROW-LEVEL SECURITY (same model: staff CRUD; candidate own/read; clients none)
-- ===========================================================================
alter table public.course_completion_config enable row level security;
alter table public.course_final_assessment  enable row level security;
alter table public.certificates             enable row level security;
alter table public.course_graduations       enable row level security;

create policy "completion_config: staff all" on public.course_completion_config for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "completion_config: candidate read" on public.course_completion_config for select to authenticated
  using (public.is_candidate());

create policy "final_assessment: staff all" on public.course_final_assessment for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "final_assessment: candidate read" on public.course_final_assessment for select to authenticated
  using (public.is_candidate());

create policy "certificates: staff all" on public.certificates for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "certificates: candidate read own" on public.certificates for select to authenticated
  using (candidate_id = public.current_candidate_id());

create policy "graduations: staff all" on public.course_graduations for all to authenticated
  using (public.is_staff()) with check (public.is_staff());
create policy "graduations: candidate read own" on public.course_graduations for select to authenticated
  using (candidate_id = public.current_candidate_id());

-- ============================================================================
-- End of learning completion / graduation migration
-- ============================================================================
