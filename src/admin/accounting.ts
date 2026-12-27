import PDFDocument from "pdfkit";
import nodemailer from "nodemailer";
import { join } from "node:path";
import type { PoolClient } from "pg";
import { dbExecuteInTransaction } from "src/db/client";
import { getDonationEarmarkLabel } from "src/donation/recipients";
import { InputError } from "./import";

export const kroner = (n: number) =>
  new Intl.NumberFormat("da-DK", { style: "currency", currency: "DKK" }).format(
    n,
  );
export const danishDate = (iso: string) => iso.split("-").reverse().join(".");
export const time = (at: Date) =>
  at.toLocaleString("da-DK", {
    timeZone: "Europe/Copenhagen",
    dateStyle: "short",
    timeStyle: "short",
  });

type Allocation = { earmark: string; amount: number };
type Voucher = {
  id: string;
  booked: string;
  description: string;
  amount: number;
  fee: number;
  sent_at: Date | null;
  matched_rule: string | null;
  charges: { code: string; amount: number; allocations: Allocation[] }[];
  totals: Allocation[];
};

export async function voucher(db: PoolClient, id: string) {
  const {
    rows: [data],
  } = await db.query<Voucher>(
    `with bank as (select * from bank_transaction where id=$1 and matched_at is not null),
    details as (select c.short_id as code,d.amount,d.gateway_metadata->>'bank_msg' as msg,
      jsonb_agg(jsonb_build_object('earmark',e.recipient,'amount',e.amount) order by e.recipient) as allocations
      from charge c join donation d on d.id=c.donation_id join earmark e on e.donation_id=d.id
      where c.bank_transaction_id=$1 group by c.id,d.id having sum(e.amount)=d.amount
    union all select recipient,sum(amount),null,jsonb_agg(jsonb_build_object('earmark',earmark,'amount',amount) order by earmark)
      from (select t.recipient::text,ct.earmark,-sum(ct.amount) as amount from transfer t join charge_transfer ct on ct.transfer_id=t.id
        where t.bank_transaction_id=$1 group by 1,2) x group by recipient),
    totals as (select earmark,sum(amount) as amount from (
      select e.recipient::text as earmark,e.amount from charge c join earmark e using(donation_id) where c.bank_transaction_id=$1
      union all select ct.earmark::text,-ct.amount from transfer t join charge_transfer ct on ct.transfer_id=t.id where t.bank_transaction_id=$1
    ) t group by earmark)
    select id,booked::text,amount,fee,sent_at,matched_rule,
      coalesce(case when kind='bank' then (select msg from details where msg is not null limit 1) end,description) as description,
      (select jsonb_agg(to_jsonb(d)-'msg' order by code) from details d) as charges,
      (select jsonb_agg(t order by earmark='drift',earmark) from totals t) as totals
    from bank where amount+fee=(select sum(amount) from details) and amount+fee=(select sum(amount) from totals)`,
    [id],
  );
  if (!data)
    throw new InputError(
      "Bilaget findes ikke eller stemmer ikke med posteringen.",
    );
  return data;
}

export function voucherFeeLabel(v: Voucher) {
  if (v.amount >= 0) return "Gebyr";
  if (
    v.fee < 0 &&
    v.totals.every(({ earmark }) => earmark === "drift" || earmark === "medlemskab")
  ) {
    return "Modregning af gebyrer";
  }
  return "Gebyr og kursdifference";
}

export function pdf(v: Voucher) {
  const doc = new PDFDocument({
    size: "A4",
    margin: 52,
    info: { Title: `Bankbilag ${v.id}`, Author: "Giv Effektivt" },
  });
  const chunks: Buffer[] = [];
  const result = new Promise<Buffer>((resolve, reject) => {
    doc.on("data", (chunk) => chunks.push(chunk));
    doc.on("end", () => resolve(Buffer.concat(chunks)));
    doc.on("error", reject);
  });
  const font = join(process.cwd(), "node_modules/@fontsource/open-sans/files");
  doc.registerFont("body", join(font, "open-sans-latin-400-normal.woff"));
  doc.registerFont("bold", join(font, "open-sans-latin-700-normal.woff"));
  function title(text: string) {
    doc.font("bold").fontSize(18).text(text).moveDown(0.5);
  }
  function item(text: string, amount: number, bold = false, suffix = "") {
    if (doc.y > 755) doc.addPage();
    const y = doc.y;
    const font = bold ? "bold" : "body";
    doc
      .font(font)
      .fontSize(11)
      .text(text, 52, y, { width: 345, continued: !!suffix });
    if (suffix) doc.font("body").text(suffix);
    const bottom = doc.y;
    doc.font(font).text(kroner(amount), 400, y, { width: 140, align: "right" });
    doc.x = 52;
    doc.y = Math.max(bottom, doc.y) + 4;
  }
  title(`Giv Effektivt  /  Bankbilag ${v.id}`);
  item(`${danishDate(v.booked)}  ·  ${v.description}`, v.amount, true);
  doc.moveDown();
  title("Fordeling pr. formål");
  for (const entry of v.totals)
    item(getDonationEarmarkLabel(entry.earmark), entry.amount);
  if (v.fee) {
    doc.moveDown(0.5);
    item(voucherFeeLabel(v), -v.fee, true);
  }
  doc.moveDown();
  title(v.amount < 0 ? "Overførsler" : "Betalinger");
  for (const c of v.charges) {
    if (doc.y > 730) doc.addPage();
    if (c.allocations.length === 1) {
      item(
        `${c.code}  ·  `,
        c.amount,
        true,
        getDonationEarmarkLabel(c.allocations[0].earmark),
      );
      continue;
    }
    item(c.code, c.amount, true);
    for (const entry of c.allocations)
      item(`    ${getDonationEarmarkLabel(entry.earmark)}`, entry.amount);
  }
  if (v.fee) item(voucherFeeLabel(v), -v.fee, true);
  item(
    v.amount < 0 ? "Hævet fra bankkontoen" : "Indsat på bankkontoen",
    v.amount,
    true,
  );
  doc.end();
  return result;
}

export async function sendVouchers(ids: string[], resend: boolean) {
  const {
    ACCOUNTING_SMTP_HOST: host,
    ACCOUNTING_SMTP_USER: user,
    ACCOUNTING_SMTP_PASSWORD: pass,
    ACCOUNTING_SMTP_FROM: from,
    SALDI_EMAIL: to,
  } = process.env;
  if (!host || !user || !pass || !from || !to)
    throw new InputError("Saldi eller mailserveren er ikke konfigureret.");
  if (!ids.length || ids.length > 50 || (resend && ids.length !== 1))
    throw new InputError("Vælg mellem 1 og 50 bilag.");
  const port = Number(process.env.ACCOUNTING_SMTP_PORT ?? 587);
  const smtp = nodemailer.createTransport({
    host,
    port,
    secure: port === 465,
    requireTLS: port !== 465,
    auth: { user, pass },
    connectionTimeout: 5000,
    greetingTimeout: 5000,
    socketTimeout: 15000,
  });
  let sent = 0;
  for (const id of new Set(ids)) {
    const data = await dbExecuteInTransaction(async (db) => {
      const claimed = await db.query(
        `update bank_transaction set sending_at=now() where id=$1 and matched_at is not null
        and (sent_at is not null)=$2 and (sending_at is null or sending_at < now()-interval '10 minutes') returning id`,
        [id, resend],
      );
      if (claimed.rowCount) return voucher(db, id);
    });
    if (!data) continue;
    try {
      const content = await pdf(data);
      await smtp.sendMail({
        from,
        to,
        subject: `Bankbilag ${id} – ${danishDate(data.booked)}`,
        text: `Bankbilag ${id}`,
        attachments: [{ filename: `bankbilag-${id}.pdf`, content }],
      });
      await dbExecuteInTransaction((db) =>
        db.query(
          "update bank_transaction set sent_at=now(),sending_at=null where id=$1",
          [id],
        ),
      );
      sent++;
    } catch (e) {
      console.error(`Sending voucher ${id} failed`, e);
      throw new InputError(
        `Der blev sendt ${sent} bilag. Kontrollér bilag ${id} i Saldi, før du prøver igen om 10 minutter.`,
      );
    }
  }
  return sent;
}
