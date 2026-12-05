-- ============================================================
-- OnCall — launch fixes (30 Nov 2026)
-- Run AFTER oncall-app-store.sql.
-- 1. Card holds: record when a payment was taken from the card.
-- 2. Boost: a ledger of applied Boost payments, so the timer can apply
--    any Boost whose poster never came back to the app (no webhook needed).
-- 3. Manual ID check for people who can't use the online check.
-- 4. Workers say whether they're a business ("trader") or a private person.
-- ============================================================

-- ---------- 1. Card holds ----------
-- Card holds only last about 7 days. Before one runs out, the timer takes the
-- payment from the card (Stripe "capture") and OnCall keeps holding it until
-- the job is approved. captured_at = when the money was taken from the card.
alter table public.payments add column if not exists captured_at timestamptz;
update public.payments set captured_at = released_at
  where captured_at is null and status = 'released';
-- 'expired' = the card hold ran out before the money was taken (needs a person).
alter table public.payments drop constraint payments_status_check;
alter table public.payments add constraint payments_status_check
  check (status = any (array['held','released','refunded','expired']));

-- ---------- 2. Boost ledger ----------
create table if not exists public.boost_payments (
  session_id text primary key,          -- Stripe Checkout session id
  task_id uuid references public.tasks(id) on delete set null,
  poster_id uuid,
  applied_at timestamptz not null default now()
);
alter table public.boost_payments enable row level security;
revoke all on public.boost_payments from anon, authenticated;
grant all on public.boost_payments to service_role;
-- Boosts applied before this ledger existed.
insert into public.boost_payments (session_id, task_id, poster_id)
  select boost_session_id, id, poster_id from public.tasks where boost_session_id is not null
  on conflict do nothing;

-- ---------- 3. Manual ID check ----------
-- id_method: 'stripe' (online check) or 'manual' (checked by a person at OnCall).
alter table public.profiles add column if not exists id_method text
  check (id_method is null or id_method in ('stripe', 'manual'));
update public.profiles set id_method = 'stripe'
  where id_method is null and verified and id_status = 'verified';

-- Who checked whom, when, and how. No ID numbers, dates of birth or images.
create table if not exists public.manual_id_checks (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  checked_at timestamptz not null default now(),
  note text
);
alter table public.manual_id_checks enable row level security;
revoke all on public.manual_id_checks from anon, authenticated;
grant all on public.manual_id_checks to service_role;

-- Run in the Supabase SQL Editor AFTER seeing the person's ID yourself
-- (video call or in person) and confirming the name matches and they're 18+:
--   select public.verify_id_manually('their-login@email.com', 'passport, video call');
create or replace function public.verify_id_manually(p_email text, p_note text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  select u.id into uid from auth.users u where lower(u.email) = lower(trim(p_email));
  if uid is null then return 'No account with that email.'; end if;
  if not exists (select 1 from public.profiles where id = uid) then
    return 'That account has no profile yet — ask them to create one first.';
  end if;
  update public.profiles set verified = true, id_status = 'verified', id_method = 'manual',
    id_verified_at = now(), id_error = null
  where id = uid;
  insert into public.manual_id_checks (user_id, note) values (uid, p_note);
  return 'Verified: ' || p_email;
end $$;
revoke all on function public.verify_id_manually(text, text) from public, anon, authenticated;

-- New profiles can't arrive already marked as manually verified.
create or replace function public.protect_new_profile()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.verified := false;
  new.id_status := 'none';
  new.id_session_id := null;
  new.id_verified_at := null;
  new.id_error := null;
  new.id_attempts := 0;
  new.id_method := null;
  new.premium := false;
  new.premium_until := null;
  return new;
end $$;

-- ---------- 4. Business ("trader") or private person ----------
-- EU consumer law: marketplaces must show whether the seller is a trader.
-- null = not answered yet. The person says it themselves; OnCall doesn't check it.
alter table public.profiles add column if not exists trader boolean;
alter table public.profiles add column if not exists business_name text
  check (business_name is null or char_length(business_name) <= 100);
grant update (trader, business_name) on public.profiles to authenticated;

-- 30 Nov, later: "private person" is the default; only registered businesses tick the box.
alter table public.profiles alter column trader set default false;
update public.profiles set trader = false where trader is null;

-- 5 Dec: trigger functions don't need to be callable through the API (Supabase security check).
revoke execute on function public.prepare_new_task() from public, anon, authenticated;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
