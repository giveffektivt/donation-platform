import type { PoolClient } from "pg";
import { getDonationEarmarkLabel } from "src/donation/recipients";
import { DonationRecipient } from "src/donation/types";
import { InputError, lockBankReconciliation } from "./import";

const smartEarmarks = [
  DonationRecipient.SmartFordeling,
  DonationRecipient.SmartFordelingGlobal,
  DonationRecipient.SmartFordelingDyr,
];

export const isSmartTransfer = (earmark: string) =>
  smartEarmarks.some((smart) => smart === earmark);

export function transferEarmarkLabel(earmark: string) {
  const label = getDonationEarmarkLabel(earmark);
  return isSmartTransfer(earmark) && earmark !== DonationRecipient.SmartFordeling
    ? `Smart fordeling – ${label}`
    : label;
}

const template = "created_at::date = date '9999-12-31'";
const receivedAllocations = `
  select a.*, c.created_at as charged_at
  from charge_earmark_allocations a join charge c on c.id = a.charge_id
  where a.transfer_id is null and c.received_at < $1::date + 1`;

function isDate(value: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000")) return false;
  const date = new Date(value);
  return Number.isFinite(+date) && date.toISOString().slice(0, 10) === value;
}

const isId = (value: string) => /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(value);

type Template = {
  id: string;
  version: string;
  earmark: string;
  recipient: string;
  amount: string;
};

type Transfer = {
  id: string;
  day: string;
  earmark: string;
  recipient: string;
  amount: number;
  recipient_total: number;
};

export async function outgoingTransfers(db: PoolClient) {
  const { rows: [{ today }] } = await db.query<{ today: string }>("select current_date::text as today");
  const { rows: templates } = await db.query<Template>(`with received as (
    select earmark, sum(amount) as amount from (${receivedAllocations}) a group by earmark
  )
  select t.id, t.updated_at::text as version, t.earmark, t.recipient,
    coalesce(r.amount, 0)::text as amount
  from transfer t left join received r using (earmark)
  where t.${template} order by t.earmark, t.recipient, t.id`, [today]);
  const { rows: awaiting } = await db.query<Transfer>(`select t.id, t.created_at::date::text as day,
    t.earmark, t.recipient, sum(ct.amount) as amount,
    sum(sum(ct.amount)) over (partition by t.recipient) as recipient_total
    from transfer t join charge_transfer ct on ct.transfer_id = t.id
    where t.bank_transaction_id is null and t.created_at <= now()
    group by t.id order by t.created_at desc, t.recipient, t.earmark, t.id`);
  return { today, templates, awaiting };
}

export async function previewOutgoingTransfer(db: PoolClient, id: string, version: string, day: string) {
  if (!isId(id) || !isDate(day)) throw new InputError("Vælg en gyldig overførselsdato.");
  const { rows: [row] } = await db.query<{ amount: string }>(`select coalesce(sum(a.amount), 0)::text as amount
    from transfer t left join (${receivedAllocations}) a using (earmark)
    where t.id = $2 and t.${template} and t.updated_at::text = $3 and $1::date <= current_date
    group by t.id`, [day, id, version]);
  if (!row) throw new InputError("Datoen er i fremtiden, eller modtageren er ændret. Kontrollér datoen, eller opdatér siden.");
  return row.amount;
}

export async function changeTransferDestination(
  db: PoolClient,
  id: string,
  version: string,
  destination: string,
) {
  if (!isId(id) || !isId(destination) || id === destination)
    throw new InputError("Vælg en modtager.");
  await lockBankReconciliation(db);
  const result = await db.query(`update transfer t set recipient = d.recipient, unit = d.unit,
    unit_cost_external = d.unit_cost_external, unit_cost_conversion = d.unit_cost_conversion,
    life_cost_external = d.life_cost_external, exchange_rate = d.exchange_rate
    from transfer d where t.id = $1 and d.id = $2 and t.${template} and d.${template}
      and t.earmark = any($3::donation_recipient[]) and d.earmark <> all($3::donation_recipient[])
      and t.updated_at::text = $4`,
    [id, destination, smartEarmarks, version]);
  if (!result.rowCount) throw new InputError("Fordelingen kunne ikke ændres. Opdatér siden og prøv igen.");
}

export async function registerOutgoingTransfer(
  db: PoolClient,
  id: string,
  version: string,
  day: string,
  amount: string,
): Promise<string> {
  if (!isId(id)) throw new InputError("Vælg et formål.");
  if (!isDate(day)) throw new InputError("Vælg en gyldig overførselsdato.");
  if (!/^\d+(\.\d+)?$/.test(amount)) throw new InputError("Vis beløbet igen før registrering.");
  await lockBankReconciliation(db);
  const { rows: [row] } = await db.query<{ transfer_id: string }>(`with source as materialized (
    select * from transfer where id = $2 and ${template} and updated_at::text = $3 for update
  ), eligible as materialized (
    select a.* from (${receivedAllocations}) a join source s using (earmark)
  ), registered as (
    insert into transfer (earmark, recipient, unit, unit_cost_external, unit_cost_conversion,
      life_cost_external, exchange_rate, created_at)
    select earmark, recipient, unit, unit_cost_external, unit_cost_conversion,
      life_cost_external, exchange_rate, $1::date
    from source where $1::date <= current_date and $4::numeric > 0
      and $4::numeric = (select sum(amount) from eligible)
    returning id
  ), allocated as (
    insert into charge_transfer (charge_id, transfer_id, donation_id, earmark, amount)
    select a.charge_id, r.id, a.donation_id, a.earmark, a.amount
    from eligible a cross join registered r order by a.charged_at, a.charge_id
  )
  select id as transfer_id from registered`, [day, id, version, amount]);
  if (!row) throw new InputError("Beløbet eller modtageren kan have ændret sig, eller datoen er i fremtiden. Vis beløbet igen før registrering.");
  return row.transfer_id;
}
