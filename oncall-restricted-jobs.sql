-- ============================================================
-- OnCall — block jobs that need a licence, registration or Garda vetting (12 Dec 2026)
-- Run AFTER oncall-launch-fixes.sql.
-- The same word lists are in index.html (RESTRICTED_RULES); keep both in step.
-- Checked when a job is posted AND when its title/description/category is edited,
-- so the rule can't be skipped by going around the app.
-- ============================================================
create or replace function public.restricted_job_reason(t text)
returns text language sql immutable set search_path = '' as $$
  select case
    when t ~* '\y(babysit\w*|baby-?sitt\w*|child-?mind\w*|nann(y|ies)|au ?pairs?|childcare|creche|school (run|pick-?ups?|drop-?offs?)|(mind|minding|watch|watching|look after|looking after|collect|pick up)\s+(my|our|the)\s+(kids?|children|child|son|daughter|baby|toddler|granny|grandad|mum|dad|mother|father)|carers?|care worker|elderly care|home ?care|personal care)\y'
      then 'Children or care work'
    when t ~* '\y(give (me|us|him|her|them|my \w+) a lift|a lift (to|from|home)|need a lift|drive (me|us|him|her|them|my \w+)|taxi|chauffeur\w*|airport (run|drop(-?off)?|pick-?up))\y'
      then 'Lifts for payment'
    when t ~* '\y(alcohol|vodka|whiske?y|cigarettes?|cigs|tobacco|vapes?|vaping|prescriptions?|medication|medicines?(?! (cabinet|cupboard))|(bottles?|crates?|slabs?|naggins?|cans) of (wine|beers?|cider|vodka|gin|rum|whiske?y|prosecco|spirits|cans)|(buy|get|collect|pick up|deliver|bring)\s+(me\s+)?(\d+\s+|some\s+|a\s+)?(wine|beers?|cans|cider|gin|rum|prosecco|spirits|smokes))\y'
      then 'Alcohol, tobacco or medicines'
    when t ~* '\y(gas(?! (bbq|barbecue|barbeque|bottle|cylinder))|boilers?(?! suit)|electric(al|ian|s)?|wiring|re-?wir\w*|fuse ?box|consumer unit|light fittings?|sockets?|roof(s|ing|er)?(?! (rack|box|bars?))|chimneys?|scaffold\w*|asbestos)\y'
      then 'Needs a registered professional'
  end
$$;

create or replace function public.check_restricted_job()
returns trigger language plpgsql set search_path = '' as $$
declare reason text;
begin
  reason := public.restricted_job_reason(coalesce(new.title,'') || ' ' || coalesce(new.description,'') || ' ' || coalesce(new.category,''));
  if reason is not null then
    raise exception 'restricted_job: %', reason using errcode = 'P0001';
  end if;
  return new;
end $$;
revoke execute on function public.check_restricted_job() from public, anon, authenticated;

drop trigger if exists check_restricted_job on public.tasks;
create trigger check_restricted_job
  before insert or update of title, description, category on public.tasks
  for each row execute function public.check_restricted_job();
