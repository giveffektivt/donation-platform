import {
  autoRenewFailedRecurringDonations,
  charge,
  logError,
  sendNewEmails,
} from "src";
import { fillMissingTransferHistoryRates } from "src/admin/transfer-history-rates";
import { sendCompanyChargeReceipts } from "src/company-receipts/send";
import { dbExecuteInTransaction } from "src/db/client";

export async function POST(req: Request) {
  try {
    if (!process.env.CRON_API_KEY) {
      throw new Error("CRON_API_KEY is not defined");
    }

    if (
      req.headers.get("Authorization") !== `Bearer ${process.env.CRON_API_KEY}`
    ) {
      return Response.json({ message: "Unauthorized" }, { status: 401 });
    }

    await charge();
    await sendNewEmails();
    await autoRenewFailedRecurringDonations();
    await sendCompanyChargeReceipts();
    await fillMissingTransferHistoryRates(dbExecuteInTransaction).catch((err) => logError("Transfer history ECB rates:", err));

    return Response.json({ message: "OK" });
  } catch (err) {
    await logError("api/cron:", err);
    return Response.json({ message: "Something went wrong" }, { status: 500 });
  }
}
