import crypto from 'node:crypto';
import { env } from '@/lib/env';
import { SePayPgClient } from 'sepay-pg-node';

export interface PaymentProviderCreateInput {
  paymentId: string;
  amount: number;
  orderCode: string;
  returnUrl: string;
}

export interface PaymentProviderCreateResult {
  redirectUrl: string;
  providerTxnId: string;
  checkoutForm?: {
    action: string;
    fields: Record<string, string | number>;
    fieldOrder: string[];
  };
  raw?: unknown;
}

export interface WebhookVerifyResult {
  valid: boolean;
  paymentId: string;
  providerTxnId: string;
  amount: number;
  eventId: string;
  status: 'SUCCESS' | 'FAILED';
}

export interface PaymentProvider {
  name: string;
  create(input: PaymentProviderCreateInput): Promise<PaymentProviderCreateResult>;
  verifyWebhook(headers: Headers, body: string): Promise<WebhookVerifyResult>;
  refund(input: { paymentId: string; providerTxnId: string; amount: number; reason: string }): Promise<{ providerRefundId: string }>;
}

export class SePayProvider implements PaymentProvider {
  name = 'sepay';

  async create(input: PaymentProviderCreateInput): Promise<PaymentProviderCreateResult> {
    if (!env.SEPAY_MERCHANT_ID || !env.SEPAY_SECRET_KEY) {
      throw new Error('Missing SEPAY_MERCHANT_ID or SEPAY_SECRET_KEY');
    }

    const client = new SePayPgClient({
      env: env.SEPAY_ENV,
      merchant_id: env.SEPAY_MERCHANT_ID,
      secret_key: env.SEPAY_SECRET_KEY,
    });
    const invoiceNumber = crypto.randomUUID();
    const fields = client.checkout.initOneTimePaymentFields({
      merchant: env.SEPAY_MERCHANT_ID,
      operation: 'PURCHASE',
      payment_method: 'BANK_TRANSFER',
      order_invoice_number: invoiceNumber,
      order_amount: input.amount,
      currency: 'VND',
      order_description: `Thanh toan OCOP ${input.orderCode}`,
      success_url: input.returnUrl,
      error_url: input.returnUrl,
      cancel_url: input.returnUrl,
    });
    const checkoutFields: Record<string, string | number> = {};
    for (const [key, value] of Object.entries(fields)) {
      if (typeof value === 'string' || typeof value === 'number') {
        checkoutFields[key] = value;
      }
    }

    return {
      redirectUrl: new URL(`/pay/sepay/${input.paymentId}`, env.APP_URL).toString(),
      providerTxnId: `SEPAY-INIT-${invoiceNumber}`,
      checkoutForm: {
        action: client.checkout.initCheckoutUrl(),
        fields: checkoutFields,
        fieldOrder: Object.keys(checkoutFields),
      },
    };
  }

  async verifyWebhook(): Promise<WebhookVerifyResult> {
    throw new Error('SePay IPN verification has not been implemented');
  }

  async refund(): Promise<{ providerRefundId: string }> {
    throw new Error('SePay refunds are handled manually and are not implemented here');
  }
}

const providers: Record<string, PaymentProvider> = {
  sepay: new SePayProvider(),
};

export function getProvider(name: string): PaymentProvider {
  const p = providers[name];
  if (!p) throw new Error(`Unknown payment provider: ${name}`);
  return p;
}
