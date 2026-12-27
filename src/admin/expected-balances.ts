import {
  getDonationEarmarkLabel,
  getDonationRecipientLabel,
} from "src/donation/recipients";
import { DonationRecipient } from "src/donation/types";
import {
  getDonationCauseArea,
  mapFromNorwegianOrgId,
  norwegianCauseAreas,
} from "src/helpers/norway-shim";

type Balance = { earmark: string; amount: number };
const danish = new Intl.Collator("da-DK");

export function groupExpectedBalances(balances: Balance[]) {
  const otherEarmarks = [DonationRecipient.Drift, DonationRecipient.Medlemskab];
  const otherRows = otherEarmarks.flatMap((earmark) =>
    balances.filter((balance) => balance.earmark === earmark),
  );
  const grouped = Map.groupBy(
    balances.filter((balance) => !otherRows.includes(balance)),
    ({ earmark }) => getDonationCauseArea(earmark),
  );
  const groups = [...norwegianCauseAreas, undefined].flatMap((area) => {
    const group = grouped.get(area);
    if (!group) return [];
    const heading = area?.isActive ? area.name : undefined;
    const standard = area && mapFromNorwegianOrgId(area.standardOrganizationId);
    const rows = group
      .map((balance) => ({
        ...balance,
        label: heading
          ? getDonationRecipientLabel(balance.earmark)
          : getDonationEarmarkLabel(balance.earmark),
      }))
      .sort((a, b) =>
        Number(b.earmark === standard) - Number(a.earmark === standard) ||
        danish.compare(a.label, b.label),
      );
    return [{ id: area?.id ?? "other", heading, rows }];
  });
  if (otherRows.length)
    groups.push({
      id: "operations",
      heading: undefined,
      rows: otherRows.map((row) => ({
        ...row,
        label: getDonationEarmarkLabel(row.earmark),
      })),
    });
  return groups;
}
