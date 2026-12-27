import { bankCode, bankText, lostText } from "./import";

export type MatchAction = "new" | "monthly" | "change" | "once" | "start_monthly";

export type BankSuggestion = {
  id: string;
  code: string;
  name: string | null;
  email: string | null;
  amount: number;
  reason: string;
  actions: MatchAction[];
  monthlyStart: string | null;
};

export function bankSuggestionTargets() {
  return `
    select distinct on (d.code) d.id,d.donor_id,d.frequency,d.cancelled,d.amount,d.created_at,d.code,
      nullif(trim(p.name),'') as name,p.email,lower(trim(p.name)) as lname
    from (
      select d.*,d.gateway_metadata->>'bank_msg' as code,
        min(d.donor_id::text) over w = max(d.donor_id::text) over w as one_donor,
        count(*) filter (where d.frequency='monthly' and not d.cancelled) over w as active_monthlies
      from donation d
      where d.method='Bank transfer' and d.gateway_metadata->>'bank_msg' ~ '^d-[0-9a-z]{4}$'
      window w as (partition by d.gateway_metadata->>'bank_msg')
    ) d join donor p on p.id=d.donor_id
    where d.one_donor and d.active_monthlies<=1
    order by d.code,(d.frequency='monthly' and not d.cancelled) desc,d.created_at desc,d.cancelled,d.id`;
}

export function bankSuggestions(b: string) {
  const text = bankText(`${b}.description`);
  const days = `(${b}.booked-(case when coded then code_history.booked else last_booked end))`;
  const months = `round(${days}/30.4375)`;
  return `(
    with evidence as (
      select coalesce(${bankCode(`${b}.description`)}, r.bank_msg) as code,
        r.bank_msg as rule, h.donor_id, h.monthly_code, h.last_booked,
        prior.amount as last_amount, prior.code as history_code,
        s.donation_id as start_id, start_donation.gateway_metadata->>'bank_msg' as start_code, s.first_booked,
        substring(${text} from '(?:^|[^a-z0-9])d[- ]([a-z0-9]{3,5})(?:[^a-z0-9]|$)') as token
      from (values (1)) v(x)
      left join bank_rule r on r.description=${text} and r.bank_msg is not null
      left join lateral bank_matched_text(${text}, ${b}.booked, ${b}.id) h on true
      left join lateral (
        select p.amount, refs.code from bank_transaction p
        join lateral (
          select case when count(distinct d.gateway_metadata->>'bank_msg')=1
              and count(d.gateway_metadata->>'bank_msg')=count(*) then min(d.gateway_metadata->>'bank_msg') end as code
          from charge c join donation d on d.id=c.donation_id
          where c.bank_transaction_id=p.id and c.status='charged' and d.method='Bank transfer' and d.donor_id=h.donor_id
          having count(*)>0
        ) refs on true
        where p.booked=h.last_booked and (p.booked,p.id)<(${b}.booked,${b}.id)
          and p.kind='bank' and p.amount>0 and p.matched_at is not null
          and ${bankText("p.description")}=${text}
        order by p.id desc limit 1
      ) prior on true
      left join lateral bank_monthly_start(${b}.id) s on true
      left join donation start_donation on start_donation.id=s.donation_id
    ), signals as (
      select t.*,
        coalesce(t.code=e.code,false) as coded,
        coalesce(t.code=e.rule,false) as ruled,
        coalesce(t.donor_id=e.donor_id,false) as known_text,
        coalesce(t.donor_id=e.donor_id and t.code=e.monthly_code,false) as monthly_text,
        case when t.donor_id=e.donor_id then e.last_booked end as last_booked,
        case when t.donor_id=e.donor_id then e.last_amount end as last_amount,
        case when t.donor_id=e.donor_id then e.history_code end as history_code,
        case when t.code=e.start_code and t.donor_id=e.donor_id then e.start_id end as monthly_start_id,
        case when t.code=e.start_code and t.donor_id=e.donor_id then e.first_booked end as monthly_start,
        coalesce(e.token is not null and one_edit_apart(e.token,substring(t.code from 3)),false) as near_code,
        coalesce(not ${lostText(b)} and length(t.lname)>3 and position(t.lname in ${text})>0,false) as named,
        t.frequency in ('once','monthly') and not t.cancelled and last.paid is null and t.amount=${b}.amount as pending,
        t.frequency='monthly' and not t.cancelled and bank_month_paid(t.id,${b}.booked) as covered,
        last.paid,last.verified
      from bank_targets t cross join evidence e
      left join lateral (
        select max(c.created_at)::date as paid,
          max(p.booked) filter (where p.kind='bank' and p.matched_at is not null and (p.booked,p.id)<(${b}.booked,${b}.id)) as verified
        from charge c left join bank_transaction p on p.id=c.bank_transaction_id
        where c.donation_id=t.id and c.status='charged'
      ) last on true
      where (t.code=e.code or t.donor_id=e.donor_id
        or (e.token is not null and one_edit_apart(e.token,substring(t.code from 3)))
        or (length(t.lname)>3 and position(t.lname in ${text})>0)
        or (t.frequency in ('once','monthly') and not t.cancelled and t.amount=${b}.amount
          and t.created_at::date between ${b}.booked-7 and ${b}.booked))
    ), ranked as (
      select *, (coded or monthly_text or monthly_start is not null or (near_code and (amount=${b}.amount or named or known_text))) as specific,
        frequency='monthly' and not cancelled and not covered as monthly,
        case when coded then 90 when monthly_start is not null then 85 when monthly_text then 80
          when code=history_code then 75
          when pending and created_at::date between ${b}.booked-7 and ${b}.booked then 70
          when near_code and (amount=${b}.amount or named or known_text) then 60
          when known_text then 50 when named then 40 else 0 end as score
      from signals
    ), shortlisted as (
      select distinct on (case when specific or score in (70,75) then id else donor_id end) r.*,
        bank_previous_donation(donor_id,${b}.booked,${b}.id) as previous
      from ranked r where score>0
        and (score>=60 or not exists (select from ranked better where better.donor_id=r.donor_id and better.score>=60))
        and (coded or not exists (select from ranked exact where exact.coded))
      order by case when specific or score in (70,75) then id else donor_id end,
        score desc,verified desc nulls last,paid desc nulls last,created_at desc,id
    ), options as (
      select s.*, array_remove(array[
        case when pending and not covered and (specific or score=70) then 'new' end,
        case when specific and monthly and not pending and amount=${b}.amount then 'monthly' end,
        case when specific and monthly and amount<>${b}.amount and (paid is null or paid<=${b}.booked) then 'change' end,
        case when monthly_start is null and (coded or score=60 or history_code is null or code=history_code)
          and bank_scaled_earmarks(previous,${b}.amount) is not null then 'once' end,
        case when monthly_start is not null then 'start_monthly' end],null) as actions
      from shortlisted s
    ), candidates as (
      select * from options where cardinality(actions)>0
      order by score desc,last_booked desc nulls last,abs(amount-${b}.amount),created_at desc,id limit 10
    )
    select jsonb_agg(jsonb_build_object('id',coalesce(monthly_start_id,id),'code',code,'name',name,'email',email,'amount',amount,
      'reason',case when coded and ruled then 'gemt regel' when coded then case
        when covered then 'bankkoden matcher · måneden er allerede betalt'
        when monthly and amount<>${b}.amount then concat_ws(' · ', 'bankkoden matcher, men beløbet afviger', timing.last_match)
        when pending then 'bankkoden matcher en ny donation'
        when monthly then 'bankkoden matcher en månedlig donation'
        else concat_ws(' · ', 'bankkoden matcher en tidligere donation', timing.last_match) end
        when monthly_start is not null or monthly_text or known_text and score in (50,75) then
          concat_ws(' · ', case when last_amount=${b}.amount then 'samme tekst og beløb'
            when last_amount is not null then 'samme tekst, andet beløb' else 'samme tekst' end, timing.last_match)
        when score=70 then 'ligner en ny donation oprettet '||to_char(created_at,'DD.MM.YYYY')
        when score=60 then 'koden ligner' else 'navnet står i teksten' end,
      'actions',actions,'monthlyStart',to_char(monthly_start,'DD.MM.YYYY'))
      order by score desc,last_booked desc nulls last,abs(amount-${b}.amount),created_at desc,id)
    from candidates t
    left join lateral (
      select p.booked from donation d join charge c on c.donation_id=d.id
        join bank_transaction p on p.id=c.bank_transaction_id
      where t.coded and not t.ruled and d.method='Bank transfer' and d.gateway_metadata->>'bank_msg'=t.code
        and c.status='charged' and p.kind='bank' and p.matched_at is not null
        and (p.booked,p.id)<(${b}.booked,${b}.id)
      order by p.booked desc,p.id desc limit 1
    ) code_history on true
    cross join lateral (
      select 'sidst afstemt '||(case
        when ${days}=0 then 'samme dag'
        when ${days}=1 then 'dagen før'
        when ${days}<28 then ${days}||' dage tidligere'
        when ${months}=1 then 'ca. en måned tidligere'
        else 'ca. '||${months}||' måneder tidligere' end) as last_match
    ) timing
  )`;
}
