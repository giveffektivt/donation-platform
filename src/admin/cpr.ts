const cprWeights = [4, 3, 2, 7, 6, 5, 4, 3, 2, 1];

export function validCpr(tin: string) {
  const digits = tin.replaceAll("-", "");
  return /^\d{10}$/.test(digits) && cprWeights.reduce((sum, weight, i) => sum + weight * Number(digits[i]), 0) % 11 === 0;
}

export function formatCprInput(value: string) {
  const digits = value.replace(/\D/g, "").slice(0, 10);
  return digits.length <= 6 ? digits : `${digits.slice(0, 6)}-${digits.slice(6)}`;
}

export const invalidCprChecksum = "Det indtastede CPR-nummer består ikke kontrolcifferprøven. Tjek cifrene igen.";
