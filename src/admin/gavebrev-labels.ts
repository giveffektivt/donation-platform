import { GavebrevStatus } from "src/gavebrev/types";

export const statusLabels = {
  [GavebrevStatus.Created]: "Oprettet",
  [GavebrevStatus.Signed]: "Underskrevet",
  [GavebrevStatus.Rejected]: "Afvist",
  [GavebrevStatus.Error]: "Fejl",
};

export const sourceLabels = {
  income_inferred: "Vores indkomstestimat",
  income_preliminary: "Donorens indkomstestimat",
  income_verified: "Årsopgørelse",
};

export type IncomeSource = keyof typeof sourceLabels;
