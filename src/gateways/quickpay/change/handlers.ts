import type { PoolClient } from "pg";
import {
  ChargeStatus,
  confirmSubscriptionByQuickpayOrder,
  getDonationIdByChargeShortId,
  getFailedRecurringDonationByQuickpayOrder,
  insertInitialChargeQuickpay,
  logError,
  PaymentMethod,
  type QuickpayChange,
  sendFailedRecurringDonationEmail,
  sendFailedRecurringDonationEmails,
  setChargeStatusByShortId,
  setChargeQuickpayMetadata,
  setDonationCancelledByQuickpayOrder,
  setDonationMethodByQuickpayOrder,
} from "src";

async function handleSubscription(db: PoolClient, change: QuickpayChange) {
  if (!change.accepted) {
    return;
  }

  if (process.env.VERCEL_ENV === "production" && change.test_mode) {
    await logError(
      `Quickpay subscription ${change.order_id} was paid using test card, ignoring.`,
    );
    return;
  }

  if (change.state === "cancelled") {
    console.log(`Cancelling Quickpay subscription ${change.order_id}`);
    await setDonationCancelledByQuickpayOrder(db, change.order_id);
    const info = await getFailedRecurringDonationByQuickpayOrder(
      db,
      change.order_id,
    );
    await sendFailedRecurringDonationEmail(
      info.donor_id,
      info.donor_email,
      info.recipient,
      info.amount,
      info.donor_name,
    );
    return;
  }

  if (change.state === "active") {
    await confirmSubscriptionByQuickpayOrder(db, change.order_id, change.id);
  }

  if (change.acquirer === "vmpepayment") {
    // User has an option to change payment type to MobilePay on Quickpay's side.
    // Ensure this is reflected in DB, as it is important for charging recurring MobilePay subscriptions.
    await setDonationMethodByQuickpayOrder(
      db,
      change.order_id,
      PaymentMethod.MobilePay,
    );
  }

  console.log(
    `Checking the need for initial charges for Quickpay subscription ${change.order_id}`,
  );
  if (await insertInitialChargeQuickpay(db, change.order_id)) {
    console.log(
      `Created initial charges for Quickpay subscription ${change.order_id}`,
    );
  }
}

/** Add gateway response to a charge */
async function handleCharge(db: PoolClient, change: QuickpayChange) {
  if (process.env.VERCEL_ENV === "production" && change.test_mode) {
    await logError(
      `Quickpay payment ${change.order_id} was paid using test card, ignoring.`,
    );
    return;
  }

  await setChargeQuickpayMetadata(db, change.order_id, change.id);
  const [status, msg] = getChargeStatusFromOperations(change);
  if (status) {
    const isCardExpired =
      status === ChargeStatus.Error &&
      [
        "clearhaus rule violation",
        "card expired",
        "card lost or stolen",
        "card not found",
        "user action required",
        "rejected user_action_required",
        "charge amount too high. amount exceeds charge limit for agreement",
      ].includes(msg.toLocaleLowerCase());

    const log =
      status === ChargeStatus.Error && !isCardExpired ? logError : console.log;
    await log(
      `Charge ${change.order_id} is now ${status} (${msg}) with Quickpay`,
    );
    await setChargeStatusByShortId(db, {
      status,
      short_id: change.order_id,
    });

    if (isCardExpired) {
      const id = await getDonationIdByChargeShortId(db, change.order_id);
      await sendFailedRecurringDonationEmails(db, [id]);
    }
  }
}

/** run appropriate handler based on change type */
export async function quickpayHandleChange(
  db: PoolClient,
  change: QuickpayChange,
) {
  switch (change.type) {
    case "Payment":
      return await handleCharge(db, change);
    case "Subscription":
      return await handleSubscription(db, change);
  }
}

const getChargeStatusFromOperations = (
  change: QuickpayChange,
): [ChargeStatus | null, string] => {
  if (!(change.operations?.length > 0)) {
    return [null, ""];
  }

  const latest = change.operations.sort((a, b) => b.id - a.id)[0];
  const msg =
    latest.aq_status_msg?.trim() || latest.qp_status_msg?.trim() || "";

  switch (latest.qp_status_code) {
    case "40000":
      return [ChargeStatus.Error, msg];
    case "20000":
      switch (latest.type) {
        case "capture":
          return [ChargeStatus.Charged, msg];
        case "refund":
          return [ChargeStatus.Refunded, msg];
        case "cancel":
          return [ChargeStatus.Error, msg];
      }
  }
  return [null, ""];
};
