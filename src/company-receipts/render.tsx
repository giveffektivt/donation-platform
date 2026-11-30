import { render } from "@react-email/render";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { buildNorwegianCauseAreaDistribution } from "src/helpers/norway-shim";
import { companyAddressLines, type DanishCompany } from "./cvr";
import { renderReceiptPdf } from "./pdf";
import type { ReceiptPayment } from "./repository";

const recipient = [
  "Giv Effektivt",
  "C/O Effective Altruism",
  "Denmark",
  "Vesterbrogade 149, 5.",
  "1620 København V",
  "CVR: 42490903",
];
const description = [
  "Donationen vil gøre en betydelig forskel i vores fælles bestræbelser på at skabe en bedre verden gennem vores forskningsbaserede anbefalinger.",
  "Giv Effektivt står til rådighed, hvis I har spørgsmål i forbindelse med donationen eller i øvrigt.",
];
const money = new Intl.NumberFormat("da-DK", {
  style: "currency",
  currency: "DKK",
});
const date = new Intl.DateTimeFormat("da-DK", {
  timeZone: "Europe/Copenhagen",
  day: "2-digit",
  month: "2-digit",
  year: "numeric",
});
const emailDate = new Intl.DateTimeFormat("da-DK", {
  timeZone: "Europe/Copenhagen",
  day: "numeric",
  month: "long",
  year: "numeric",
});
const year = new Intl.DateTimeFormat("da-DK", {
  timeZone: "Europe/Copenhagen",
  year: "numeric",
});

export type ReceiptLayout = ReturnType<typeof buildReceiptLayout>;

function buildReceiptLayout(charge: ReceiptPayment, giver: string[]) {
  return {
    title: "Kvittering for donation",
    date: date.format(charge.charged_at).replaceAll(".", "-"),
    reference: charge.short_id,
    giver,
    recipient,
    description,
    rows: buildNorwegianCauseAreaDistribution(
      charge.earmarks,
      charge.amount,
    ).flatMap((area) =>
      area.standardSplit
        ? [
            {
              label: area.name,
              amount: money.format(area.amount),
              indented: false,
            },
          ]
        : [
            { label: area.name, amount: "", indented: false },
            ...area.organizations.map(({ name, amount }) => ({
              label: name,
              amount: money.format(amount),
              indented: true,
            })),
          ],
    ),
    total: money.format(charge.amount),
    notes: [
      ...(charge.tax_deductible
        ? [
            `Foreningen indrapporterer donationen til Skattestyrelsen primo ${Number(year.format(charge.charged_at)) + 1} i forbindelse med skattefradrag.`,
          ]
        : []),
      "Donationer til foreningen er momsfritaget, og der er ikke ydet varer eller tjenesteydelser som modydelse til dette bidrag.",
    ].join(" "),
    thankYou: "Af hjertet tak.",
  };
}

export async function renderCompanyReceipt(
  charge: ReceiptPayment,
  company: DanishCompany,
) {
  const receipt = buildReceiptLayout(charge, companyAddressLines(company));
  const greeting = `Kære ${company.name}`;
  const message = `Tusind tak for jeres gavmilde donation på ${receipt.total} den ${emailDate.format(charge.charged_at)}. Dette er en bekræftelse på, at vi har modtaget pengene på vores konto og vedhæftet finder du/I en regnskabsvenlig kvittering.`;
  const closing = "Venlig hilsen,";
  const sender = "Ulrik Johnsen";
  const role = "Direktør i Giv Effektivt";
  const html = await render(
    <html lang="da">
      <body
        style={{
          fontFamily: '"Open Sans", Arial, sans-serif',
          fontSize: 15,
          lineHeight: "20px",
          color: "#111",
        }}
      >
        <p>{greeting}</p>
        <p>{message}</p>
        <p>
          {closing}
          <br />
          {sender}
          <br />
          {role}
        </p>
      </body>
    </html>,
  );
  const logo = await readFile(
    path.join(process.cwd(), "src/company-receipts/logo.png"),
  );

  return {
    title: receipt.title,
    html,
    text: `${greeting}\n\n${message}\n\n${closing}\n${sender}\n${role}`,
    attachment: {
      filename: `kvittering-${charge.short_id}.pdf`,
      content: await renderReceiptPdf(receipt, logo),
      contentType: "application/pdf",
    },
  };
}
