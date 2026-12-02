export const SHIPPING_FREE_THRESHOLD = 300_000;
export const CENTRAL_HIGHLANDS_SHIPPING_FEE = 20_000;
export const OTHER_REGION_SHIPPING_FEE = 30_000;

// Codes are strings deliberately: province codes such as 04 must keep their leading zero.
export const CENTRAL_HIGHLANDS_PROVINCE_CODES = new Set([
  '38', '40', '42', '44', '46', '48', '51', '52', '56', '66', '68',
]);

export function calculateShippingFee(subtotal: number, provinceCode: string) {
  if (subtotal > SHIPPING_FREE_THRESHOLD) return 0;
  return CENTRAL_HIGHLANDS_PROVINCE_CODES.has(provinceCode)
    ? CENTRAL_HIGHLANDS_SHIPPING_FEE
    : OTHER_REGION_SHIPPING_FEE;
}
