import { NextRequest, NextResponse } from 'next/server';
import { handleApiError, requireAuth } from '@/lib/rbac';
import { supabaseServer } from '@/lib/supabase/server';
import { supabaseAdmin } from '@/lib/supabase/admin';
import { env } from '@/lib/env';
import { AppError } from '@/lib/errors';

export async function POST(
  _request: NextRequest,
  { params }: { params: Promise<{ id: string }> },
) {
  try {
    const user = await requireAuth();
    const { id } = await params;
    const supabase = await supabaseServer();

    const { data: order, error: orderError } = await supabase
      .from('orders')
      .select('id, code, status, total, customer_id, order_level')
      .eq('id', id)
      .maybeSingle();
    if (orderError) throw new AppError('ORDER_LOOKUP_FAILED', orderError.message, 500);
    if (!order) throw new AppError('NOT_FOUND', 'Không tìm thấy đơn hàng.', 404);
    if (order.customer_id !== user.id) throw new AppError('FORBIDDEN', 'Bạn không có quyền thanh toán đơn hàng này.', 403);
    if (order.order_level !== 'PARENT') throw new AppError('INVALID_STATE', 'Chỉ có thể thanh toán đơn hàng tổng.', 409);
    if (!['CREATED', 'PAYMENT_PENDING'].includes(order.status)) {
      throw new AppError('ORDER_STATE_INVALID', 'Đơn hàng không còn ở trạng thái chờ thanh toán.', 409);
    }

    const admin = supabaseAdmin();
    const now = new Date();
    const { data: activePayment, error: activeError } = await admin
      .from('payments')
      .select('id, status, amount, provider, expires_at')
      .eq('purpose', 'ORDER')
      .eq('reference_id', order.id)
      .in('status', ['CREATED', 'PENDING'])
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    if (activeError) throw new AppError('PAYMENT_LOOKUP_FAILED', activeError.message, 500);

    let payment = activePayment;
    if (
      activePayment
      && (
        Number(activePayment.amount) !== Number(order.total)
        || (
          activePayment.expires_at
          && new Date(activePayment.expires_at) <= now
        )
      )
    ) {
      await admin
        .from('payments')
        .update({ status: 'FAILED', updated_at: now.toISOString() })
        .eq('id', activePayment.id);
      payment = null;
    }

    if (!payment) {
      const expiresAt = new Date(
        now.getTime() + env.PAYMENT_HOLD_TTL_MINUTES * 60_000,
      ).toISOString();
      const { data: createdPayment, error: createError } = await admin
        .from('payments')
        .insert({
          purpose: 'ORDER',
          reference_id: order.id,
          customer_id: user.id,
          amount: Number(order.total),
          status: 'PENDING',
          provider: env.PAYMENT_PROVIDER,
          expires_at: expiresAt,
        })
        .select('id, status, amount, provider, expires_at')
        .single();
      if (createError) throw new AppError('PAYMENT_CREATE_FAILED', createError.message, 500);
      payment = createdPayment;
    }

    const { getProvider } = await import('@/modules/payments/providers');
    const provider = getProvider(payment.provider ?? 'sepay');
    const created = await provider.create({
      paymentId: payment.id,
      amount: Number(order.total),
      orderCode: order.code,
      returnUrl: `${env.APP_URL}/payment/result?paymentId=${payment.id}`,
    });

    const { error: transactionError } = await admin
      .from('payment_transactions')
      .insert({
        payment_id: payment.id,
        type: 'PAYMENT',
        provider: provider.name,
        provider_txn_id: created.providerTxnId,
        amount: Number(order.total),
        status: 'CREATED',
        response: {
          redirectUrl: created.redirectUrl,
          ...(created.checkoutForm ? { checkoutForm: created.checkoutForm } : {}),
        },
      });
    if (transactionError) {
      throw new AppError('PAYMENT_TRANSACTION_CREATE_FAILED', transactionError.message, 500);
    }

    return NextResponse.json({
      orderId: order.id,
      paymentId: payment.id,
      redirectUrl: created.redirectUrl,
    });
  } catch (error) {
    return handleApiError(error);
  }
}
