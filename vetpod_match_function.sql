-- ============================================================================
-- VetPod — Recruiter-side structured matching + AI ranking (event-driven MVP)
-- RUN ORDER: vetpod_schema.sql -> vetpod_candidate_pool.sql -> THIS FILE -> seed
-- (This is the single authoritative matcher. It references the normalized
--  roles/skills tables and candidate_primary_role(), so it must run AFTER
--  vetpod_candidate_pool.sql.)
--
-- Layers:
--   public._rank_and_match_core(request_id, limit)  -- internal, NO auth guard.
--   public.rank_and_match(request_id, limit)        -- app-callable wrapper with
--                                                      staff/service-role guard.
--   public.on_client_request_submitted()            -- AFTER INSERT trigger that
--                                                      runs matching + sends
--                                                      client & admin notifications.
--
-- Event-driven MVP flow:
--   client inserts client_request (status='open')
--     -> trigger runs _rank_and_match_core() immediately
--     -> top 4 candidate_matches stored
--     -> client gets access (RLS) + a 'match_ready' notification
--     -> every admin gets an 'admin_match' notification
--   No Edge Function, no scheduled job. rank_and_match() also stays callable
--   directly from the application (e.g. to re-rank later).
--
-- Scoring (capped at 100):
--   specialization match ....... 40      primary role match ......... 20
--   location match ............. 20      secondary role match ........ 8
--   availability (avail 10/open 5)       skill/software/language overlap
--   salary-in-budget ........... 15        (proficiency-weighted) ... cap 12
--   AI rank_score * 0.15 ....... cap 15
-- match_reason is client-safe (no internal ai_rank / weights).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Core matcher (no authorization check; not granted to clients/candidates).
-- Evaluates legacy fields AND normalized roles/skills/software/languages.
-- ---------------------------------------------------------------------------
create or replace function public._rank_and_match_core(
  p_request_id uuid,
  p_limit      integer default 4
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  req      public.client_requests%rowtype;
  upserted integer := 0;
begin
  select * into req from public.client_requests where id = p_request_id;
  if not found then
    raise exception 'client_request % not found', p_request_id;
  end if;

  with scored as (
    select
      c.id as candidate_id,
      least(100,
            -- ===== legacy structured terms =====
            (case when req.specialization is not null and c.specialization is not null
                   and lower(c.specialization) = lower(req.specialization)
                  then 40 else 0 end)
          + (case when req.location is not null and c.location is not null
                   and lower(c.location) = lower(req.location)
                  then 20 else 0 end)
          + (case when c.availability = 'available'      then 10
                  when c.availability = 'open_to_offers' then 5
                  else 0 end)
          + (case when c.desired_salary is null then 8
                  when (req.budget_max is null or c.desired_salary <= req.budget_max)
                   and (req.budget_min is null or c.desired_salary >= req.budget_min)
                  then 15 else 0 end)
          + coalesce(ai.rank_score, 0) * 0.15
            -- ===== normalized: primary role match =====
          + coalesce((
              select 20 from public.candidate_roles cr
                join public.roles r on r.id = cr.role_id
              where cr.candidate_id = c.id and cr.is_primary
                and (lower(r.name) = lower(coalesce(req.role_needed,''))
                  or lower(r.name) = lower(coalesce(req.specialization,'')))
              limit 1), 0)
            -- ===== normalized: secondary role match =====
          + coalesce((
              select 8 from public.candidate_roles cr
                join public.roles r on r.id = cr.role_id
              where cr.candidate_id = c.id and not cr.is_primary
                and (lower(r.name) = lower(coalesce(req.role_needed,''))
                  or lower(r.name) = lower(coalesce(req.specialization,'')))
              limit 1), 0)
            -- ===== normalized: skill / software / language overlap (proficiency-weighted) =====
          + (select least(12, coalesce(sum(
                 case cs.proficiency_level
                   when 'expert' then 4 when 'advanced' then 3
                   when 'intermediate' then 2 else 1 end), 0))
             from public.candidate_skills cs
               join public.skills s on s.id = cs.skill_id
             where cs.candidate_id = c.id
               and position(lower(s.name) in lower(
                     coalesce(req.title,'') || ' ' || coalesce(req.role_needed,'') || ' '
                  || coalesce(req.specialization,'') || ' ' || coalesce(req.description,''))) > 0)
      )::numeric(5,2) as score,
      c.specialization, c.location, c.availability, ai.rank_score
    from public.candidates c
    left join public.candidate_ai_profiles ai on ai.candidate_id = c.id
    where c.status in ('qualified', 'training_completed')   -- eligible pool
      and c.availability <> 'not_available'
  ),
  ranked as (
    select *, row_number() over (order by score desc, candidate_id) as rn
    from scored
    where score > 0
  ),
  upsert as (
    insert into public.candidate_matches
      (client_request_id, candidate_id, match_score, match_reason, status)
    select
      p_request_id, candidate_id, score,
      concat_ws('; ',
        case when specialization is not null then 'specialization=' || specialization end,
        case when location       is not null then 'location='       || location end,
        'availability=' || availability,
        case when public.candidate_primary_role(candidate_id) is not null
             then 'primary_role=' || public.candidate_primary_role(candidate_id) end
      ),  -- client-safe: no internal ai_rank / weights
      'recommended'
    from ranked
    where rn <= greatest(p_limit, 1)
    on conflict (client_request_id, candidate_id) do update
      set match_score  = excluded.match_score,
          match_reason = excluded.match_reason
          -- status preserved (don't clobber recruiter progress)
    returning 1
  )
  select count(*) into upserted from upsert;

  update public.client_requests set status = 'matching' where id = p_request_id;
  return upserted;
end;
$$;

-- ---------------------------------------------------------------------------
-- App-callable wrapper: staff-only (service role / server-side allowed).
-- ---------------------------------------------------------------------------
create or replace function public.rank_and_match(
  p_request_id uuid,
  p_limit      integer default 4
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null and not public.is_staff() then
    raise exception 'Only recruiters or admins may run matching'
      using errcode = '42501';
  end if;
  return public._rank_and_match_core(p_request_id, p_limit);
end;
$$;

grant execute on function public.rank_and_match(uuid, integer) to authenticated;
-- _rank_and_match_core is intentionally NOT granted to authenticated.

-- ---------------------------------------------------------------------------
-- Event-driven trigger: run matching the moment a request is submitted.
-- ---------------------------------------------------------------------------
create or replace function public.on_client_request_submitted()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_count integer;
  v_admin uuid;
begin
  -- Only auto-match submitted requests, not drafts.
  if new.status <> 'open' then
    return new;
  end if;

  v_count := public._rank_and_match_core(new.id, 4);

  -- (6) Client gets a notification that matches are ready (access via RLS).
  insert into public.notifications (recipient_id, title, message, type)
  values (new.client_id,
          'Your candidate matches are ready',
          format('We matched %s candidate(s) for "%s".', v_count, new.title),
          'match_ready');

  -- (7) Every admin is notified.
  for v_admin in select id from public.profiles where role = 'admin' loop
    insert into public.notifications (recipient_id, title, message, type)
    values (v_admin,
            'New clinic request matched',
            format('Request "%s" generated %s candidate match(es).', new.title, v_count),
            'admin_match');
  end loop;

  return new;
end;
$$;

drop trigger if exists trg_client_request_match on public.client_requests;
create trigger trg_client_request_match
  after insert on public.client_requests
  for each row execute function public.on_client_request_submitted();

-- Usage (manual re-rank from the app, e.g. as a recruiter):
--   select public.rank_and_match('<client_request_id>');       -- top 4
--   select public.rank_and_match('<client_request_id>', 6);    -- top 6
