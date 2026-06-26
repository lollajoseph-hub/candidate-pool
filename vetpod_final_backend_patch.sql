-- ============================================================================
-- VetPod — FINAL backend patch (additive only)
-- Run LAST: after vetpod_schema.sql, vetpod_candidate_pool.sql,
--           vetpod_match_function.sql.
--
-- Closes the only two gaps found in the production audit:
--   (4) Recruiter-APPROVED professional summary (not raw AI output) exposed
--       on the client resume.
--   (6) Training badges exposed as a SIMPLE string array (no frontend joins).
--
-- Nothing else is changed. No tables, RLS, triggers, matching, audit, or
-- candidate-pool objects are altered.
-- ============================================================================

-- (4) Dedicated recruiter-approved summary. Lives on candidate_ai_profiles,
--     which is staff-writable only (candidates cannot edit it; clients cannot
--     read the table). The raw `summary` stays internal; only the approved one
--     is surfaced through the client view below.
alter table public.candidate_ai_profiles
  add column if not exists approved_summary text;

comment on column public.candidate_ai_profiles.approved_summary is
  'Recruiter-approved professional summary shown to clients via vetpod_resume. Distinct from the raw AI-generated `summary`.';

-- (4)+(6) Recreate the client resume view with ONLY these two changes:
--   * professional_summary now reads ai.approved_summary (approved, not raw).
--   * badges is now a simple JSON array of badge names, e.g. ["CSR Certified"].
-- All other columns/filters are byte-for-byte identical to the original.
create or replace view public.vetpod_resume as
select
  c.id as candidate_id,
  p.full_name,
  ai.approved_summary                     as professional_summary,   -- (4) approved, not raw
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
  (select jsonb_agg(b.badge_name order by b.awarded_at)
     from public.badges b where b.candidate_id = c.id)                 as badges,   -- (6) simple string array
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

-- ============================================================================
-- End of final backend patch
-- ============================================================================
