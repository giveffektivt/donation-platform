import type { PoolClient } from "pg";
import { InputError, lockBankReconciliation } from "./import";

const transferNumberFields = {
  unit_cost_external: "Pris pr. kildeenhed (USD)",
  unit_cost_conversion: "GE-enheder pr. kildeenhed",
  life_cost_external: "Pris pr. reddet liv (USD)",
};

const markdownFields = {
  unit_cost_notes: "Kilde og noter til enhedspris",
  life_cost_notes: "Kilde og noter til pris pr. reddet liv",
  effectiveness_status: "Status for effektestimat",
  receipt: "Kvittering",
  allocation_receipt: "Fordelingsbilag",
  report: "Rapport",
  geography: "Geografi og øvrige oplysninger",
};

const textFields = { unit_gw: "Enhed hos kilden", message_recipient: "Besked til modtager", ...markdownFields };
type MetaField = keyof typeof textFields | "receipt_on";
type NumberField = keyof typeof transferNumberFields;
export type DetailsField = MetaField | NumberField | "unit";
const metaFields = [...Object.keys(textFields), "receipt_on"] as MetaField[];
const numberFields = Object.keys(transferNumberFields) as NumberField[];
const reviewableFields = new Set<string>([...metaFields, ...numberFields, "unit"]);
const prefillFields = ["unit_gw", "unit_cost_conversion", "unit_cost_notes"] as const;

export type TransferDetails = Record<DetailsField, string | null> & {
  id: string;
  version: string;
  todo_fields: DetailsField[];
  mixed_fields: NumberField[];
  recipient: string;
  registered_on: string;
  booked_on: string | null;
  bank_message: string | null;
  amount: number;
  amount_usd: number | null;
  exchange_rate: string | null;
  group_size: number;
  prefilled_from: string | null;
};

type Member = Record<DetailsField, string | null> & {
  id: string;
  version: string;
  history_id: string | null;
  history_version: string | null;
  recipient: string;
  registered_on: string;
  bank_id: string | null;
  booked_on: string | null;
  bank_message: string | null;
  amount: number;
  exchange_rate: string | null;
  todo_fields: DetailsField[];
  imported_rate: string | null;
  observed_on: string | null;
};
type Group = { row: TransferDetails; members: Member[]; historyId: string | null };

const unique = <T>(values: T[]) => [...new Set(values)];
const known = (values: (string | null)[]) => unique(values.filter((value): value is string => !!value));
const postingKey = ({ bank_id, registered_on }: Member) => bank_id ? `bank:${bank_id}` : `registered:${registered_on}`;

async function transferGroups(db: PoolClient) {
  const { rows } = await db.query<Member>(`with allocations as (
    select transfer_id, sum(amount) as amount from charge_transfer group by transfer_id
  )
  select t.id, t.updated_at::text as version, h.id as history_id, h.updated_at::text as history_version, t.recipient,
    t.created_at::date::text as registered_on, b.id::text as bank_id, b.booked::text as booked_on, b.description as bank_message,
    coalesce(a.amount, 0) as amount, t.unit,
    trim_scale(t.unit_cost_external)::text as unit_cost_external, trim_scale(t.unit_cost_conversion)::text as unit_cost_conversion,
    trim_scale(t.life_cost_external)::text as life_cost_external,
    trim_scale(coalesce(case when t.exchange_rate > 0 then t.exchange_rate end, h.exchange_rate, fx.rate))::text as exchange_rate,
    h.unit_gw, h.unit_cost_notes, h.life_cost_notes,
    h.effectiveness_status, h.message_recipient, h.receipt_on::text, h.receipt, h.allocation_receipt, h.report, h.geography,
    coalesce(h.todo_fields, '{}'::text[]) as todo_fields, trim_scale(h.exchange_rate)::text as imported_rate, h.ecb_rate_on::text as observed_on
  from transfer t left join allocations a on a.transfer_id = t.id
  left join transfer_history_member m on m.transfer_id = t.id
  left join transfer_history h on h.id = m.history_id
  left join bank_transaction b on b.id = t.bank_transaction_id and b.matched_at is not null
  left join transfer_history_ecb_rate fx on fx.booked_on = b.booked
  where t.created_at::date <> date '9999-12-31'
  order by coalesce(b.booked, t.created_at::date) desc, t.recipient, t.unit, b.id desc nulls last, t.created_at desc, t.id`);
  const historyCounts = new Map<string, number>();
  for (const { history_id } of rows) {
    if (history_id) historyCounts.set(history_id, (historyCounts.get(history_id) ?? 0) + 1);
  }
  return [...Map.groupBy(rows, (t) => JSON.stringify([postingKey(t), t.recipient, t.unit])).values()].map((members): Group => {
    const [first] = members;
    const histories = [...Map.groupBy(members.filter((m) => m.history_id), (m) => m.history_id).values()].map(([m]) => m);
    const onlyHistory = histories.length === 1 ? histories[0].history_id : null;
    const metadata = Object.fromEntries(metaFields.map((key) => {
      const values = known(histories.map((h) => h[key]));
      const separator = key === "message_recipient" ? " · " : key === "unit_gw" ? " / " : "\n\n";
      return [key, key === "receipt_on" ? values[0] ?? null : values.join(separator) || null];
    })) as Record<MetaField, string | null>;
    const mixedFields: NumberField[] = [];
    const numbers = Object.fromEntries(numberFields.map((key) => {
      const values = known(members.map((t) => t[key]));
      if (values.length > 1) mixedFields.push(key);
      return [key, values.length === 1 ? values[0] : null];
    })) as Record<NumberField, string | null>;
    const rates = known(members.map((m) => m.exchange_rate));
    const amountUsd = rates.length > 0 && members.every((m) => Number(m.amount) === 0 || m.exchange_rate)
      ? members.reduce((sum, m) => sum + (m.exchange_rate ? Number(m.amount) / Number(m.exchange_rate) : 0), 0)
      : null;
    return {
      members,
      historyId: onlyHistory && historyCounts.get(onlyHistory) === members.filter((m) => m.history_id === onlyHistory).length ? onlyHistory : null,
      row: {
        ...metadata, ...numbers, id: first.id, unit: first.unit, recipient: first.recipient, registered_on: first.registered_on,
        booked_on: first.booked_on, bank_message: first.bank_message,
        version: JSON.stringify(members.map((m) => [m.id, m.version, m.bank_id, m.booked_on, m.history_id, m.history_version, m.exchange_rate])),
        amount: members.reduce((sum, m) => sum + Number(m.amount), 0), amount_usd: amountUsd, group_size: members.length,
        exchange_rate: rates.length === 1 ? rates[0] : null,
        todo_fields: unique(histories.flatMap((m) => m.todo_fields)).filter((key) => reviewableFields.has(key)).sort(),
        mixed_fields: mixedFields, prefilled_from: null,
      },
    };
  });
}

export async function getTransferDetails(db: PoolClient) {
  const groups = await transferGroups(db);
  const previous = new Map<string, TransferDetails>();
  return [...groups].reverse().map(({ row, members }) => {
    const key = JSON.stringify([row.recipient, row.unit]);
    const prior = previous.get(key);
    previous.set(key, row);
    if (!prior || !row.unit || members.some((m) => m.history_id)) return row;
    const prefilled = { ...row };
    for (const field of prefillFields) {
      if (row[field] === null && prior[field] !== null && (field !== "unit_cost_conversion" || !row.mixed_fields.includes(field))) {
        prefilled[field] = prior[field];
        prefilled.prefilled_from = prior.booked_on ?? prior.registered_on;
      }
    }
    return prefilled;
  }).reverse();
}

const isId = (value: string) => /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(value);
const isDate = (value: string) => /^\d{4}-\d{2}-\d{2}$/.test(value) && !value.startsWith("0000") &&
  Number.isFinite(Date.parse(value)) && new Date(value).toISOString().slice(0, 10) === value;

export async function saveTransferDetails(db: PoolClient, form: FormData) {
  const field = (name: string) => String(form.get(name) ?? "").trim();
  const id = field("id");
  if (!isId(id)) throw new InputError("Vælg en registreret overførsel.");
  await lockBankReconciliation(db);
  const groups = await transferGroups(db);
  const group = groups.find(({ members }) => members.some((m) => m.id === id));
  if (!group) throw new InputError("Vælg en registreret overførsel.");
  const { row, members, historyId } = group;
  if (row.version !== field("version")) throw new InputError("Oplysningerne er ændret. Genindlæs siden, før du gemmer igen.");

  const todoFields = form.has("save_todos") ? unique(form.getAll("todo_field").map(String)).sort() : row.todo_fields;
  if (todoFields.some((key) => !reviewableFields.has(key))) throw new InputError("Ukendt felt til opfølgning.");
  const transfer: Record<string, string | null> = {};
  for (const key of numberFields) {
    if (!form.has(key)) continue;
    const value = field(key).replace(",", ".");
    if (value && (!/^\d{1,15}(\.\d{1,12})?$/.test(value) || Number(value) <= 0)) {
      throw new InputError(`${transferNumberFields[key]} skal være et positivt tal.`);
    }
    if (value || !row.mixed_fields.includes(key)) transfer[key] = value || null;
  }
  if (form.has("unit")) {
    const unit = field("unit") || null;
    if (unit && unit.length > 200) throw new InputError("Enhed hos Giv Effektivt er for lang.");
    if (unit !== row.unit && groups.some((other) => other.row.recipient === row.recipient &&
      postingKey(other.members[0]) === postingKey(members[0]) && other.row.unit === unit)) {
      throw new InputError("Der findes allerede en gruppe med den enhed for denne overførsel og modtager.");
    }
    transfer.unit = unit;
  }

  const details = Object.fromEntries(metaFields.map((key) => [key, row[key]])) as Record<MetaField, string | null>;
  for (const [key, label] of Object.entries(textFields) as [keyof typeof textFields, string][]) {
    if (!form.has(key)) continue;
    const raw = field(key);
    const value = key === "message_recipient" ? raw.replace(/[^\S\r\n]*[\r\n]+[^\S\r\n]*/g, " ") : raw;
    if (value !== row[key] && value.length > (key === "unit_gw" ? 200 : 10000)) throw new InputError(`${label} er for lang.`);
    details[key] = value || null;
  }
  if (form.has("receipt_on")) {
    const receiptDate = field("receipt_on");
    if (receiptDate && !isDate(receiptDate)) throw new InputError("Kontrollér kvitteringsdatoen.");
    details.receipt_on = receiptDate || null;
  }

  const ids = members.map(({ id }) => id);
  let sharedHistory = historyId;
  const columns = [...metaFields, "todo_fields"];
  const args = [...metaFields.map((key) => details[key]), todoFields];
  const params = columns.map((_, i) => `$${i + 1}`);
  if (sharedHistory) {
    await db.query(`update transfer_history set (${columns.join(", ")}) = row(${params.join(", ")}) where id = $${args.length + 1}`, [...args, sharedHistory]);
  } else {
    const rates = known(members.map((m) => m.imported_rate));
    const observations = known(members.map((m) => m.observed_on));
    if (rates.length > 1) {
      await db.query(`update transfer t set exchange_rate = h.exchange_rate from transfer_history_member m
        join transfer_history h on h.id = m.history_id where t.id = m.transfer_id and t.id = any($1::uuid[])
        and t.exchange_rate is null and h.exchange_rate is not null`, [ids]);
    }
    const rate = rates.length === 1 ? rates[0] : null;
    const { rows: [history] } = await db.query<{ id: string }>(`insert into transfer_history (${columns.join(", ")}, exchange_rate, ecb_rate_on)
      values (${params.join(", ")}, $${args.length + 1}, $${args.length + 2}) returning id`,
    [...args, rate, rate && observations.length === 1 ? observations[0] : null]);
    sharedHistory = history.id;
  }
  await db.query(`insert into transfer_history_member (transfer_id, history_id) select id, $2 from unnest($1::uuid[]) as members(id)
    on conflict (transfer_id) do update set history_id = excluded.history_id
    where transfer_history_member.history_id <> excluded.history_id`, [ids, sharedHistory]);

  const updates = Object.keys(transfer).map((key, i) => ({ key, parameter: `$${i + 1}::${key === "unit" ? "text" : "numeric"}` }));
  if (updates.length) {
    await db.query(`update transfer set ${updates.map(({ key, parameter }) => `${key} = ${parameter}`).join(", ")}
      where id = any($${updates.length + 1}::uuid[]) and (${updates.map(({ key, parameter }) => `${key} is distinct from ${parameter}`).join(" or ")})`,
    [...Object.values(transfer), ids]);
  }
  if (numberFields.some((key) => key in transfer)) {
    const rate = row.exchange_rate;
    const defaults = [
      ...numberFields.filter((key) => key in transfer || !row.mixed_fields.includes(key)).map((key) => ({ key, value: `source.${key}` })),
      ...(rate ? [{ key: "exchange_rate", value: "source.effective_rate" }] : []),
    ];
    await db.query(`update transfer template set ${defaults.map(({ key, value }) => `${key} = ${value}`).join(", ")}
      from (select t.*, $2::numeric as effective_rate from transfer t where t.id = $1) source
      where template.created_at::date = date '9999-12-31'
        and template.recipient = source.recipient and template.unit is not distinct from source.unit
        and (${defaults.map(({ key, value }) => `template.${key} is distinct from ${value}`).join(" or ")})
        and not exists (
          select from transfer newer where newer.recipient = source.recipient
            and newer.unit is not distinct from source.unit and newer.created_at::date <> date '9999-12-31'
            and newer.created_at > source.created_at
        )`, [row.id, rate]);
  }
}
