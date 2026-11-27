import { notFound, redirect } from 'next/navigation';
import { z } from 'zod';
import { SePayCheckoutForm } from '@/components/payments/SePayCheckoutForm';
import { supabaseServer } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';

const checkoutResponseSchema = z.object({
  checkoutForm: z.object({
    action: z.string().url(),
    fields: z.record(z.string(), z.union([z.string(), z.number()])),
    fieldOrder: z.array(z.string()).optional(),
  }),
});

const allowedCheckoutHosts = new Set(['pay-sandbox.sepay.vn', 'pay.sepay.vn']);
const legacyFieldOrder = [
  'operation',
  'payment_method',
  'order_invoice_number',
  'order_amount',
  'currency',
  'order_description',
  'success_url',
  'error_url',
  'cancel_url',
  'merchant',
  'signature',
];

export default async function SePayCheckoutPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  const supabase = await supabaseServer();
  const { data: payment, error: paymentError } = await supabase
    .from('payments')
    .select('id, status, provider, expires_at')
    .eq('id', id)
    .maybeSingle();
  if (paymentError) throw new Error(paymentError.message);
  if (!payment || payment.provider !== 'sepay') notFound();

  if (
    !['CREATED', 'PENDING'].includes(payment.status)
    || (payment.expires_at && new Date(payment.expires_at) <= new Date())
  ) {
    redirect(`/payment/result?paymentId=${encodeURIComponent(payment.id)}`);
  }

  const { data: transaction, error: transactionError } = await supabase
    .from('payment_transactions')
    .select('response')
    .eq('payment_id', payment.id)
    .eq('provider', 'sepay')
    .eq('type', 'PAYMENT')
    .order('created_at', { ascending: false })
    .limit(1)
    .maybeSingle();
  if (transactionError) throw new Error(transactionError.message);

  const parsed = checkoutResponseSchema.safeParse(transaction?.response);
  if (!parsed.success) throw new Error('SePay checkout form is missing or invalid');

  const action = new URL(parsed.data.checkoutForm.action);
  if (action.protocol !== 'https:' || !allowedCheckoutHosts.has(action.hostname)) {
    throw new Error('SePay checkout URL is not allowed');
  }

  const fields = parsed.data.checkoutForm.fields;
  const fieldOrder = parsed.data.checkoutForm.fieldOrder
    ?? legacyFieldOrder.filter((name) => Object.hasOwn(fields, name));
  if (
    fieldOrder.length !== Object.keys(fields).length
    || new Set(fieldOrder).size !== fieldOrder.length
    || fieldOrder.some((name) => !Object.hasOwn(fields, name))
  ) {
    throw new Error('SePay checkout field order is missing or invalid');
  }

  return (
    <SePayCheckoutForm
      action={action.toString()}
      fields={fields}
      fieldOrder={fieldOrder}
    />
  );
}
