import {
  getDonationEarmarkLabel,
  getDonationRecipientLabel,
} from "src/donation/recipients";
import {
  getDonationCauseArea,
  mapFromNorwegianOrgId,
  norwegianCauseAreas,
} from "src/helpers/norway-shim";

type Balance = { earmark: string; amount: number };
const danish = new Intl.Collator("da-DK");

export function groupExpectedBalances(balances: Balance[]) {
  const grouped = Map.groupBy(balances, ({ earmark }) =>
    getDonationCauseArea(earmark),
  );
  return [...norwegianCauseAreas, undefined].flatMap((area) => {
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
}
