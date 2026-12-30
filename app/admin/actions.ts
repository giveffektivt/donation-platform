"use server";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { logout, requireAdmin } from "src/admin/auth";
import { dbExecuteInTransaction } from "src/db/client";
import {
  InputError,
  addRule,
  ignore,
  ignoreMatchingText,
  importStatement,
  manualMatch,
  matchQrPayments,
  matchTransfers,
  parseStatement,
  removeRule,
  restore,
} from "src/admin/import";
import { reconcileProviders } from "src/admin/settlements";
import { sendVouchers } from "src/admin/accounting";
import { changeAdminGavebrevStatus, createAdminGavebrev, saveAdminGavebrevCheckin, saveAdminGavebrevTaxChoice, stopAdminGavebrev } from "src/admin/gavebrev";
import { changeTransferDestination, previewOutgoingTransfer, registerOutgoingTransfer } from "src/admin/transfers";
import { saveTransferDetails } from "src/admin/transfer-history";
import { closeSkatExport, confirmGaveskema, correctSkatCpr, mergeSkatDonor, prepareSkatExport, saveMaxTaxDeduction } from "src/admin/skat";

export async function signOut() {
  await logout();
}

async function requireMatched(id: string) {
  const {
    rows: [row],
  } = await dbExecuteInTransaction((db) =>
    db.query("select matched_at,problem from bank_transaction where id=$1", [
      id,
    ]),
  );
  if (!row?.matched_at)
    throw new InputError(
      row?.problem?.split("\n")[0] ?? "Kunne ikke matche udbetalingen.",
    );
}

export async function previewTransfer(id: string, version: string, day: string) {
  await requireAdmin();
  try {
    const amount = await dbExecuteInTransaction((db) => previewOutgoingTransfer(db, id, version, day));
    return { amount };
  } catch (error) {
    if (!(error instanceof InputError)) throw error;
    return { error: error.message };
  }
}

export type Result = { message?: string; error?: string };

export async function perform(form: FormData): Promise<Result> {
  await requireAdmin();
  const field = (key: string) => String(form.get(key) ?? "");
  const picked = () =>
    form.getAll("picked").flatMap((v) => String(v).split(","));
  const id = field("id");
  const rule = form.has("remember") ? field("rule") : null;
  let message: string | undefined;
  let imported = false;
  try {
    switch (field("action")) {
      case "import": {
        const file = form.get("file");
        if (
          !(file instanceof File) ||
          !file.size ||
          file.size > 10 * 1024 * 1024
        )
          throw new InputError("Vælg en CSV-fil på højst 10 MB.");
        const rows = parseStatement(new Uint8Array(await file.arrayBuffer()));
        const { added, matched } = await dbExecuteInTransaction((db) =>
          importStatement(db, rows),
        );
        const warnings = await reconcileProviders({ untried: true });
        message = [
          `${added} nye posteringer. ${matched} bankposteringer matchet.`,
          ...warnings,
        ].join(" ");
        imported = true;
        break;
      }
      case "match": {
        const action = field("match_action");
        const target = field("target");
        if (action !== "new" && action !== "monthly" && action !== "change" && action !== "once" && action !== "start_monthly")
          throw new InputError("Vælg, hvordan betalingen skal registreres.");
        if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(target))
          throw new InputError("Vælg en donation igen.");
        await dbExecuteInTransaction((db) =>
          manualMatch(db, id, field("code"), rule, action, target),
        );
        message = "Betalingen er registreret.";
        break;
      }
      case "ignore":
        await dbExecuteInTransaction((db) => ignore(db, id));
        message = "Posteringen er markeret som ikke relevant.";
        break;
      case "ignore_matching_text":
        await dbExecuteInTransaction((db) => ignoreMatchingText(db, id, field("rule")));
        message = "Reglen er gemt. Posteringer, der matcher den, ignoreres.";
        break;
      case "restore":
        await dbExecuteInTransaction((db) => restore(db, id));
        message = "Posteringen afventer afstemning igen.";
        break;
      case "match_payout":
        await reconcileProviders({ id, key: field("key") });
        await requireMatched(id);
        message = "Udbetalingen er matchet.";
        break;
      case "retry": {
        const warnings = await reconcileProviders({
          id: id || undefined,
        });
        message = [
          "Afregninger er kontrolleret. Se eventuelle resterende posteringer på siden.",
          ...warnings,
        ].join(" ");
        break;
      }
      case "rule": {
        const code = form.has("code") ? field("code") : null;
        const count = await dbExecuteInTransaction((db) =>
          addRule(db, field("description"), code),
        );
        message =
          code === null
            ? `Reglen er gemt. ${count} åbne posteringer er markeret som ikke relevante.`
            : `Reglen er gemt. ${count} posteringer er matchet med ${code.trim().toLowerCase()}.`;
        break;
      }
      case "forget": {
        const count = await dbExecuteInTransaction((db) =>
          removeRule(db, field("description")),
        );
        if (count === null) break;
        const reopened =
          count === 0
            ? "Ingen posteringer skal afstemmes igen."
            : count === 1
              ? "1 postering afventer afstemning igen."
              : `${count} posteringer afventer afstemning igen.`;
        message = `Reglen er fjernet. ${reopened} Tidligere match er bevaret.`;
        break;
      }
      case "match_qr":
        await dbExecuteInTransaction((db) => matchQrPayments(db, id, picked()));
        message = "Udbetalingen er matchet.";
        break;
      case "change_transfer_destination":
        await dbExecuteInTransaction((db) =>
          changeTransferDestination(db, id, field("version"), field("destination")),
        );
        message = "Fordelingen er gemt.";
        break;
      case "register_transfer":
        await dbExecuteInTransaction((db) =>
          registerOutgoingTransfer(db, id, field("version"), field("day"), field("amount")),
        );
        message = "Overførslen er registreret og afventer afstemning.";
        break;
      case "save_transfer_details":
        await dbExecuteInTransaction((db) => saveTransferDetails(db, form));
        message = "Oplysningerne er gemt.";
        break;
      case "match_transfer":
        await dbExecuteInTransaction((db) => matchTransfers(db, id, picked()));
        message = "Overførslen er matchet.";
        break;
      case "create_gavebrev":
        await dbExecuteInTransaction((db) => createAdminGavebrev(db, field));
        message = "Gavebrevet er oprettet.";
        break;
      case "status_gavebrev":
        await dbExecuteInTransaction((db) => changeAdminGavebrevStatus(db, id, field("previous"), field("status")));
        message = "Gavebrevets status er gemt.";
        break;
      case "stop_gavebrev":
        await dbExecuteInTransaction((db) => stopAdminGavebrev(db, id));
        message = "Gavebrevet er stoppet.";
        break;
      case "gavebrev_checkin":
        await dbExecuteInTransaction((db) => saveAdminGavebrevCheckin(db, id, field("year"), field("source"), field("amount")));
        message = field("source") === "percentage_tier_threshold" ? "Tringrænsen er gemt." : "Indkomsten er gemt.";
        break;
      case "gavebrev_tax_choice":
        await dbExecuteInTransaction((db) => saveAdminGavebrevTaxChoice(db, id, field("year"), field("choice")));
        message = "Skattevalget er gemt.";
        break;
      case "prepare_skat":
        await dbExecuteInTransaction((db) => prepareSkatExport(db, field("year")));
        message = "CSV-filen er klar til download.";
        break;
      case "confirm_skat":
      case "discard_skat": {
        const confirm = field("action") === "confirm_skat";
        await dbExecuteInTransaction((db) => closeSkatExport(db, id, confirm));
        message = confirm ? "Indberetningen er registreret." : "CSV-kladden er kasseret.";
        break;
      }
      case "confirm_gaveskema":
        await dbExecuteInTransaction((db) => confirmGaveskema(db, field("version")));
        message = "Gaveskemaet er registreret som indberettet.";
        break;
      case "max_tax_deduction":
        await dbExecuteInTransaction((db) => saveMaxTaxDeduction(db, field("year"), field("value")));
        message = "Fradragsgrænsen er gemt.";
        break;
      case "correct_skat_cpr":
        await dbExecuteInTransaction((db) => correctSkatCpr(db, id, field("previous"), field("tin")));
        message = "CPR-nummeret er rettet.";
        break;
      case "merge_skat_donor":
        await dbExecuteInTransaction((db) => mergeSkatDonor(db, id, field("target")));
        message = "Donorprofilerne er lagt sammen.";
        break;
      case "send": {
        const count = await sendVouchers(
          form.getAll("id").map(String),
          form.has("resend"),
        );
        message = `${count} bilag sendt til Saldi.`;
        break;
      }
      default:
        throw new InputError("Ukendt handling.");
    }
  } catch (error) {
    if (!(error instanceof InputError))
      console.error(
        "Adminhandling mislykkedes",
        field("action"),
        (error as { code?: string }).code,
      );
    return {
      error:
        error instanceof InputError
          ? error.message
          : "Handlingen mislykkedes. Kontrollér status, eller bed om teknisk hjælp.",
    };
  }
  if (imported && message)
    redirect(
      "/admin?" + new URLSearchParams({ vis: "afstem", besked: message }),
    );
  revalidatePath("/admin");
  return { message };
}
