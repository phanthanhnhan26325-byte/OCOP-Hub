import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { handleApiError, requireRole } from '@/lib/rbac';
import { supabaseAdmin } from '@/lib/supabase/admin';

const bodySchema = z.object({
  action: z.enum(['COMPLETE', 'CANCEL', 'RETURN_SENT']),
  reason: z.string().trim().max(1000).optional(),
  bankName: z.string().trim().min(2).max(120).optional(),
  accountHolder: z.string().trim().min(2).max(120).optional(),
  accountNumber: z.string().trim().regex(/^[0-9 -]{4,34}$/).optional(),
  contactPhone: z.string().trim().min(8).max(24).regex(/^[0-9+(). -]+$/).optional(),
}).superRefine((body, ctx) => {
  if (body.action === 'CANCEL') {
    for (const field of ['bankName', 'accountHolder', 'accountNumber', 'contactPhone'] as const) {
      if (!body[field]) {
        ctx.addIssue({ code: 'custom', path: [field], message: 'Vui lòng nhập đầy đủ thông tin nhận hoàn tiền.' });
      }
    }
  }
});

export async function POST(req: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  try {
    const user = await requireRole('CUSTOMER');
    const { id } = await params;
    if (!z.string().uuid().safeParse(id).success) {
      return NextResponse.json({ error: { code: 'VALIDATION', message: 'Mã đơn hàng không hợp lệ.' } }, { status: 400 });
    }
    const parsed = bodySchema.safeParse(await req.json());
    if (!parsed.success) {
      return NextResponse.json({ error: { code: 'VALIDATION', message: parsed.error.issues.map(issue => issue.message).join('; ') } }, { status: 400 });
    }

    const admin = supabaseAdmin();
    const { data, error } = parsed.data.action === 'CANCEL'
      ? await admin.rpc('customer_update_order_with_refund_details', {
        p_customer: user.id,
        p_order: id,
        p_action: parsed.data.action,
        p_reason: parsed.data.reason ?? null,
        p_evidence_path: null,
        p_contact_phone: parsed.data.contactPhone ?? null,
        p_bank_name: parsed.data.bankName ?? null,
        p_account_holder: parsed.data.accountHolder ?? null,
        p_account_number: parsed.data.accountNumber ?? null,
      })
      : await admin.rpc('customer_update_order', {
        p_customer: user.id,
        p_order: id,
        p_action: parsed.data.action,
        p_reason: parsed.data.reason ?? null,
        p_evidence_path: null,
        p_contact_phone: null,
      });
    if (error) throw new Error(error.message);
    return NextResponse.json(data);
  } catch (error) {
    return handleApiError(error);
  }
}
