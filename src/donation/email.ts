import { getLargeDonationBcc } from "./receipt-bcc";
import {
  type BankTransferInfo,
  DonationRecipient,
  type DonationToEmail,
  dbExecuteInTransaction,
  EmailedStatus,
  getBankAccount,
  getDonationsToEmail,
  buildNorwegianCauseAreaDistribution,
  getDonationEarmarkLabel,
  logError,
  setDonationEmailed,
} from "src";

type TemplateEmail = {
  to: string;
  bcc?: string;
  templateId: string;
  data: Record<string, unknown>;
};

async function sendTemplateEmail({ to, bcc, templateId, data }: TemplateEmail) {
  if (!process.env.MAILERSEND_API_KEY) {
    throw new Error("MAILERSEND_API_KEY is not defined");
  }
  const response = await fetch("https://api.mailersend.com/v1/email", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${process.env.MAILERSEND_API_KEY}`,
      "Content-Type": "application/json",
      Accept: "application/json",
    },
    body: JSON.stringify({
      to: [{ email: to }],
      ...(bcc ? { bcc: [{ email: bcc }] } : {}),
      template_id: templateId,
      personalization: [{ email: to, data }],
    }),
    signal: AbortSignal.timeout(15_000),
    redirect: "error",
    cache: "no-store",
  });
  const text = await response.text();
  let body: unknown = text || undefined;
  try {
    body = text ? JSON.parse(text) : undefined;
  } catch {}
  return { statusCode: response.status, body };
}

export function daysUntilNextYear(now = new Date()) {
  const year = now.getFullYear();
  const days =
    (Date.UTC(year + 1, 0, 1) - Date.UTC(year, now.getMonth(), now.getDate())) /
    86_400_000;
  const midnight = new Date(year, now.getMonth(), now.getDate());
  return now.getTime() > midnight.getTime() ? days - 1 : days;
}

export async function sendNewEmails() {
  await dbExecuteInTransaction(async (db) => {
    const donationsToEmail = await getDonationsToEmail(db);
    if (donationsToEmail.length < 1) {
      return;
    }

    console.log(
      `Sending ${donationsToEmail.length} donation email(s):`,
      donationsToEmail.map((d) => d.id),
    );
    for (const donation of donationsToEmail) {
      try {
        await setDonationEmailed(db, donation.id, EmailedStatus.Attempted);
        await sendReceiptEmail(donation);
        await setDonationEmailed(db, donation.id, EmailedStatus.Yes);
      } catch (err) {
        await logError(`Error sending email for ID "${donation.id}"`, err);
      }
    }
  });
}

export function buildDonationEmailDistribution(
  donation: Pick<DonationToEmail, "amount" | "earmarks">,
) {
  const distribution = buildNorwegianCauseAreaDistribution(
    donation.earmarks,
    donation.amount,
  ).flatMap((causeArea) => {
    if (causeArea.standardSplit) {
      return [
        {
          name: causeArea.name,
          amount: `${causeArea.amount.toLocaleString("da-DK")} kr`,
        },
      ];
    }

    return [
      { name: causeArea.name, amount: "" },
      ...causeArea.organizations.map((organization) => ({
        name: `↳ ${organization.name}`,
        amount: `${organization.amount.toLocaleString("da-DK")} kr`,
      })),
    ];
  });

  return [
    ...distribution,
    { name: "Sum", amount: `${donation.amount.toLocaleString("da-DK")} kr` },
  ];
}

export async function sendReceiptEmail(
  donation: DonationToEmail,
  bank?: BankTransferInfo,
) {
  const is_membership =
    donation.earmarks.length === 1 &&
    donation.earmarks[0].recipient === DonationRecipient.Medlemskab;
  const distribution = buildDonationEmailDistribution(donation);

  const days_until_next_year = daysUntilNextYear();

  const result = await sendTemplateEmail({
    to: donation.email,
    bcc: getLargeDonationBcc(donation),
    templateId: process.env.MAILERSEND_TEMPLATE_RECEIPT,
    data: {
      subject_prefix: process.env.VERCEL_ENV === "production" ? "" : "DEV: ",
      donation_id: donation.id,
      is_membership,
      distribution,
      suggest_membership: donation.suggest_membership,

      amount: donation.amount.toLocaleString("da-DK"),
      frequency: donation.frequency,
      tax_deductible: donation.tax_deductible,
      bank_account: getBankAccount(),
      bank_msg: bank?.msg ?? null,
      referral_code: donation.referral_code,
      days_until_next_year,
    },
  });
  if (result.statusCode !== 202) {
    throw new Error(`Failed to send email: ${JSON.stringify(result)}`);
  }

  if (result.body) {
    await logError(
      `Email for receipt ID ${donation.id} was probably sent, but with possible errors or warnings`,
      result.body,
    );
  }
}

export async function sendFailedRecurringDonationEmail(
  donor_id: string,
  email: string,
  recipient: DonationRecipient,
  amount: number,
  donor_name?: string,
  payment_link?: string,
) {
  const bcc = process.env.BCC_FAILED_RECURRING_DONATION_EMAIL;
  const result = await sendTemplateEmail({
    to: email,
    bcc: bcc && bcc !== email ? bcc : undefined,
    templateId: process.env.MAILERSEND_TEMPLATE_PAYMENT_EXPIRED,
    data: {
      subject_prefix: process.env.VERCEL_ENV === "production" ? "" : "DEV: ",
      amount: amount.toLocaleString("da-DK"),
      name: donor_name ?? null,
      recipient: getDonationEarmarkLabel(recipient),
      payment_link: payment_link ?? null,
    },
  });
  if (result.statusCode !== 202) {
    throw new Error(`Failed to send email: ${JSON.stringify(result)}`);
  }

  if (result.body) {
    await logError(
      `Email for failed recurring donation to donor ID ${donor_id} was probably sent, but with possible errors or warnings`,
      result.body,
    );
  }
}
