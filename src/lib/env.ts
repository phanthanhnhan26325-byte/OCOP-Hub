function getSepayEnvironment(): 'sandbox' | 'production' {
  const value = process.env.SEPAY_ENV ?? 'sandbox';
  if (value !== 'sandbox' && value !== 'production') {
    throw new Error('SEPAY_ENV must be "sandbox" or "production"');
  }
  return value;
}

const sepayEnvironment = getSepayEnvironment();

export const env = {
  SUPABASE_URL: process.env.NEXT_PUBLIC_SUPABASE_URL ?? '',
  SUPABASE_ANON_KEY: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? '',
  SUPABASE_SERVICE_ROLE_KEY: process.env.SUPABASE_SERVICE_ROLE_KEY ?? '',
  APP_URL: process.env.NEXT_PUBLIC_APP_URL ?? 'http://localhost:3000',
  PAYMENT_PROVIDER: process.env.PAYMENT_PROVIDER ?? 'mock',
  PAYMENT_WEBHOOK_SECRET: process.env.PAYMENT_WEBHOOK_SECRET ?? 'dev-secret',
  PAYMENT_HOLD_TTL_MINUTES: Number(process.env.PAYMENT_HOLD_TTL_MINUTES ?? 30),
  SEPAY_ENV: sepayEnvironment,
  SEPAY_MERCHANT_ID: process.env.SEPAY_MERCHANT_ID ?? '',
  SEPAY_SECRET_KEY: process.env.SEPAY_SECRET_KEY ?? '',
  SEPAY_IPN_SECRET: process.env.SEPAY_IPN_SECRET ?? '',
};

export function assertEnv() {
  if (!env.SUPABASE_URL || !env.SUPABASE_ANON_KEY) {
    throw new Error('Missing NEXT_PUBLIC_SUPABASE_URL / NEXT_PUBLIC_SUPABASE_ANON_KEY');
  }
}
