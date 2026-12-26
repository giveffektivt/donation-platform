import { DonationRecipient } from "./types";

const smartFordeling = "Smart fordeling";
const globalHealth = "Global sundhed og fattigdom";

export const donationRecipientLabels = {
  [DonationRecipient.Medlemskab]: "Giv Effektivts medlemskab",
  [DonationRecipient.StorVelkendtEffekt]: "Stor og velkendt effekt",
  [DonationRecipient.SmartFordeling]: smartFordeling,
  [DonationRecipient.SmartFordelingGlobal]: smartFordeling,
  [DonationRecipient.SmartFordelingDyr]: smartFordeling,
  [DonationRecipient.Andet]: "Andet",
  [DonationRecipient.Myggenet]: "Myggenet mod malaria",
  [DonationRecipient.Malariamedicin]: "Medicin mod malaria",
  [DonationRecipient.AVitamin]: "A-vitamin mod fejlernæring",
  [DonationRecipient.Spædbørnsvacciner]: "Vacciner til spædbørn",
  [DonationRecipient.Kontantoverførsler]:
    "Kontantoverførsler til verdens fattigste",
  [DonationRecipient.Ormekur]: "Ormekur",
  [DonationRecipient.Dyrevelfærd]: "Dyrevelfærd",
  [DonationRecipient.Fødevareomstilling]: "Fødevareomstilling",
  [DonationRecipient.Drift]: "Giv Effektivts arbejde og vækst",
} satisfies Record<DonationRecipient, string>;

const standaloneLabels: Partial<Record<DonationRecipient, string>> = {
  [DonationRecipient.SmartFordelingGlobal]: globalHealth,
  [DonationRecipient.StorVelkendtEffekt]: globalHealth,
  [DonationRecipient.SmartFordelingDyr]: "Dyrevelfærd og fødevareomstilling",
};

export const getDonationRecipientLabel = (recipient: string) =>
  Object.hasOwn(donationRecipientLabels, recipient)
    ? donationRecipientLabels[recipient as DonationRecipient]
    : recipient;

export const getDonationEarmarkLabel = (recipient: string) =>
  Object.hasOwn(standaloneLabels, recipient)
    ? standaloneLabels[recipient as DonationRecipient]!
    : getDonationRecipientLabel(recipient);

export const transferRecipientLabels = Object.fromEntries(
  Object.entries({
    "Against Malaria Foundation": DonationRecipient.Myggenet,
    "Malaria Consortium": DonationRecipient.Malariamedicin,
    "Helen Keller International": DonationRecipient.AVitamin,
    "New Incentives": DonationRecipient.Spædbørnsvacciner,
    "Give Directly": DonationRecipient.Kontantoverførsler,
    "SCI Foundation": DonationRecipient.Ormekur,
  }).map(([organization, recipient]) => [
    organization,
    getDonationEarmarkLabel(recipient),
  ]),
);
