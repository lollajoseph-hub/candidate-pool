-- ============================================================================
-- VetPod — DEV/TEST seed data
-- Run AFTER vetpod_schema.sql, vetpod_candidate_pool.sql, vetpod_match_function.sql
-- For local/dev only. In production, users are created via Supabase Auth.
-- profiles rows are auto-created by the on_auth_user_created trigger.
-- ============================================================================

-- 1. Auth users (trigger creates matching public.profiles rows) -------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('11111111-1111-1111-1111-111111111111', 'admin@vetpod.dev',
     '{"role":"admin","full_name":"Ava Admin"}'),
  ('22222222-2222-2222-2222-222222222222', 'recruiter@vetpod.dev',
     '{"role":"recruiter","full_name":"Rita Recruiter"}'),
  ('33333333-3333-3333-3333-333333333333', 'client@vetpod.dev',
     '{"role":"client","full_name":"Clara Client"}'),
  ('a0000000-0000-0000-0000-0000000000a1', 'cand1@vetpod.dev',
     '{"role":"candidate","full_name":"Sam Surgeon"}'),
  ('a0000000-0000-0000-0000-0000000000a2', 'cand2@vetpod.dev',
     '{"role":"candidate","full_name":"Dana Dentist"}'),
  ('a0000000-0000-0000-0000-0000000000a3', 'cand3@vetpod.dev',
     '{"role":"candidate","full_name":"Ed Emergency"}'),
  ('a0000000-0000-0000-0000-0000000000a4', 'cand4@vetpod.dev',
     '{"role":"candidate","full_name":"Sara Scalpel"}'),
  ('a0000000-0000-0000-0000-0000000000a5', 'cand5@vetpod.dev',
     '{"role":"candidate","full_name":"Nora NotAvailable"}')
on conflict (id) do nothing;

-- 2. Recruiter profile-extension ---------------------------------------------
insert into public.recruiters (id, profile_id, agency_name, territory) values
  ('22220000-0000-0000-0000-000000000001',
   '22222222-2222-2222-2222-222222222222', 'VetPod Talent', 'Texas')
on conflict (id) do nothing;

-- 3. Candidates (now incl. expanded professional fields) ---------------------
insert into public.candidates
  (id, profile_id, recruiter_id, specialization, location, availability,
   desired_salary, status, country, timezone, weekly_hours_available,
   preferred_shift, employment_status, years_customer_service_experience)
values
  ('c0000000-0000-0000-0000-0000000000c1', 'a0000000-0000-0000-0000-0000000000a1',
   '22220000-0000-0000-0000-000000000001', 'Surgery',   'Austin', 'available',
   100000, 'qualified', 'USA', 'America/Chicago', 40, 'day', 'open_to_work', 5),
  ('c0000000-0000-0000-0000-0000000000c2', 'a0000000-0000-0000-0000-0000000000a2',
   '22220000-0000-0000-0000-000000000001', 'Dentistry', 'Austin', 'open_to_offers',
   90000,  'qualified', 'USA', 'America/Chicago', 30, 'evening', 'employed', 3),
  ('c0000000-0000-0000-0000-0000000000c3', 'a0000000-0000-0000-0000-0000000000a3',
   '22220000-0000-0000-0000-000000000001', 'Emergency', 'Dallas', 'available',
   110000, 'training_completed', 'USA', 'America/Chicago', 40, 'overnight', 'open_to_work', 6),
  ('c0000000-0000-0000-0000-0000000000c4', 'a0000000-0000-0000-0000-0000000000a4',
   '22220000-0000-0000-0000-000000000001', 'Surgery',   'Austin', 'open_to_offers',
   115000, 'qualified', 'USA', 'America/Chicago', 40, 'flexible', 'open_to_work', 4),
  ('c0000000-0000-0000-0000-0000000000c5', 'a0000000-0000-0000-0000-0000000000a5',
   '22220000-0000-0000-0000-000000000001', 'Surgery',   'Austin', 'not_available',
   95000,  'qualified', 'USA', 'America/Chicago', 20, 'day', 'employed', 2)
on conflict (id) do nothing;

-- 4. AI rank profiles --------------------------------------------------------
insert into public.candidate_ai_profiles
  (candidate_id, summary, skills, strengths, rank_score, model_version, generated_at)
values
  ('c0000000-0000-0000-0000-0000000000c1', 'Strong CSR generalist.',
   '["phone","scheduling"]', '["calm"]', 92, 'rank-v1', now()),
  ('c0000000-0000-0000-0000-0000000000c2', 'Scheduler.',
   '["calendar"]', '["thorough"]', 80, 'rank-v1', now()),
  ('c0000000-0000-0000-0000-0000000000c3', 'Billing support.',
   '["billing"]', '["fast"]', 88, 'rank-v1', now()),
  ('c0000000-0000-0000-0000-0000000000c4', 'Senior CSR.',
   '["chat","phone"]', '["leadership"]', 85, 'rank-v1', now())
on conflict (candidate_id) do nothing;

-- 5. Candidate roles (normalized; exactly one primary each) ------------------
insert into public.candidate_roles (candidate_id, role_id, is_primary)
values
  ('c0000000-0000-0000-0000-0000000000c1', (select id from public.roles where name='CSR'), true),
  ('c0000000-0000-0000-0000-0000000000c1', (select id from public.roles where name='Live Chat Support'), false),
  ('c0000000-0000-0000-0000-0000000000c4', (select id from public.roles where name='CSR'), true),
  ('c0000000-0000-0000-0000-0000000000c2', (select id from public.roles where name='Appointment Scheduler'), true),
  ('c0000000-0000-0000-0000-0000000000c3', (select id from public.roles where name='Billing Support'), true)
on conflict (candidate_id, role_id) do nothing;

-- 6. Candidate skills (normalized; software + languages + CS) ----------------
insert into public.candidate_skills (candidate_id, skill_id, proficiency_level, years_experience)
values
  ('c0000000-0000-0000-0000-0000000000c1', (select id from public.skills where name='ezyVet' and category='Software'), 'expert', 4),
  ('c0000000-0000-0000-0000-0000000000c1', (select id from public.skills where name='Phone Support' and category='Customer Service'), 'advanced', 5),
  ('c0000000-0000-0000-0000-0000000000c1', (select id from public.skills where name='Spanish' and category='Languages'), 'advanced', 10),
  ('c0000000-0000-0000-0000-0000000000c4', (select id from public.skills where name='Cornerstone' and category='Software'), 'intermediate', 2),
  ('c0000000-0000-0000-0000-0000000000c4', (select id from public.skills where name='English' and category='Languages'), 'expert', 12),
  ('c0000000-0000-0000-0000-0000000000c2', (select id from public.skills where name='Calendar Management' and category='Administrative'), 'advanced', 3)
on conflict (candidate_id, skill_id) do nothing;

-- 7. Recruiter notes + tags (staff-only) -------------------------------------
insert into public.recruiter_notes (candidate_id, recruiter_id, note) values
  ('c0000000-0000-0000-0000-0000000000c1', '22222222-2222-2222-2222-222222222222',
   'Excellent phone presence in screening call.'),
  ('c0000000-0000-0000-0000-0000000000c1', '22222222-2222-2222-2222-222222222222',
   'Bilingual (Spanish) — good fit for LATAM clinics.');

insert into public.candidate_tags (candidate_id, tag_id, recruiter_id) values
  ('c0000000-0000-0000-0000-0000000000c1', (select id from public.recruiter_tags where name='Spanish Speaker'),
   '22222222-2222-2222-2222-222222222222'),
  ('c0000000-0000-0000-0000-0000000000c1', (select id from public.recruiter_tags where name='Ready for Placement'),
   '22222222-2222-2222-2222-222222222222')
on conflict (candidate_id, tag_id) do nothing;

-- 7b. Candidate files (internal + client-facing), roleplay, work, education ---
insert into public.candidate_files (candidate_id, file_type, bucket_id, storage_path, file_name) values
  ('c0000000-0000-0000-0000-0000000000c1','original_resume','candidate-resumes','c0000000-0000-0000-0000-0000000000c1/orig.pdf','orig.pdf'),
  ('c0000000-0000-0000-0000-0000000000c1','vetpod_resume','vetpod-resumes','c0000000-0000-0000-0000-0000000000c1/vetpod.pdf','vetpod.pdf'),
  ('c0000000-0000-0000-0000-0000000000c1','profile_photo','candidate-photos','c0000000-0000-0000-0000-0000000000c1/photo.jpg','photo.jpg'),
  ('c0000000-0000-0000-0000-0000000000c1','intro_video','intro-videos','c0000000-0000-0000-0000-0000000000c1/intro.mp4','intro.mp4'),
  ('c0000000-0000-0000-0000-0000000000c1','interview_video','interview-videos','c0000000-0000-0000-0000-0000000000c1/interview.mp4','interview.mp4'),
  ('c0000000-0000-0000-0000-0000000000c1','roleplay_audio','roleplay-audio','c0000000-0000-0000-0000-0000000000c1/rp1.mp3','rp1.mp3');

insert into public.roleplay_sessions (candidate_id, scenario_name, attempt_number, score, assessment_score, ai_feedback, completed_at)
values ('c0000000-0000-0000-0000-0000000000c1','Upset client – billing dispute',1,88,90,
        '{"summary":"Calm, empathetic, resolved the issue efficiently."}', now());

insert into public.candidate_work_history (candidate_id, job_title, organization, start_date, end_date, is_current, description) values
  ('c0000000-0000-0000-0000-0000000000c1','Veterinary CSR','PawCare Clinic','2021-01-01',null,true,'Front-desk + phone support'),
  ('c0000000-0000-0000-0000-0000000000c1','Receptionist','City Animal Hospital','2018-06-01','2020-12-01',false,'Scheduling and intake');

insert into public.candidate_education (candidate_id, institution, qualification, field_of_study, start_year, end_year) values
  ('c0000000-0000-0000-0000-0000000000c1','State College','Associate','Veterinary Technology',2016,2018);

-- 8. A course + enrollment ---------------------------------------------------
insert into public.courses (id, title, category, level, is_published, created_by)
values ('d0000000-0000-0000-0000-0000000000d1', 'Client Service 101',
        'Clinical', 'beginner', true, '11111111-1111-1111-1111-111111111111')
on conflict (id) do nothing;

insert into public.candidate_courses (candidate_id, course_id, status, progress)
values ('c0000000-0000-0000-0000-0000000000c1',
        'd0000000-0000-0000-0000-0000000000d1', 'in_progress', 40)
on conflict (candidate_id, course_id) do nothing;

-- 9. Client requests (status='open' => AFTER INSERT trigger auto-matches) -----
--    e1: legacy specialization/location request (existing behavior preserved)
insert into public.client_requests
  (id, client_id, recruiter_id, title, role_needed, specialization, location,
   headcount, budget_min, budget_max, status)
values
  ('e0000000-0000-0000-0000-0000000000e1',
   '33333333-3333-3333-3333-333333333333', '22220000-0000-0000-0000-000000000001',
   'Surgeon needed in Austin', 'Veterinary Surgeon', 'Surgery', 'Austin',
   1, 80000, 120000, 'open')
on conflict (id) do nothing;

--    e2: role/skill driven request (exercises the upgraded matcher)
insert into public.client_requests
  (id, client_id, recruiter_id, title, role_needed, specialization, location,
   headcount, status)
values
  ('e0000000-0000-0000-0000-0000000000e2',
   '33333333-3333-3333-3333-333333333333', '22220000-0000-0000-0000-000000000001',
   'Bilingual CSR with ezyVet and Spanish', 'CSR', null, 'Austin', 1, 'open')
on conflict (id) do nothing;

-- 10. Verify ------------------------------------------------------------------
select
  (select count(*) from public.candidate_matches where client_request_id = 'e0000000-0000-0000-0000-0000000000e1') as e1_matches,
  (select count(*) from public.candidate_matches where client_request_id = 'e0000000-0000-0000-0000-0000000000e2') as e2_matches,
  (select count(*) from public.notifications where type = 'match_ready') as client_notifs,
  (select count(*) from public.notifications where type = 'admin_match') as admin_notifs;
