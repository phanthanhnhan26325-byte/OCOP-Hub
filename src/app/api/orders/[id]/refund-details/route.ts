import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { handleApiError, requireRole } from '@/lib/rbac';
import { supabaseAdmin } from '@/lib/supabase/admin';

const bodySchema = z.object({
  requestId: z.string().uuid(),
  bankName: z.string().trim().min(2).max(120),
  accountHolder: z.string().trim().min(2).max(120),
  accountNumber: z.string().trim().regex(/^[0-9 -]{4,34}$/),
  contactPhone: z.string().trim().min(8).max(24).regex(/^[0-9+(). -]+$/),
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
    const { data, error } = await supabaseAdmin().rpc('save_order_refund_details', {
      p_customer: user.id,
      p_order: id,
      p_request: parsed.data.requestId,
      p_bank_name: parsed.data.bankName,
      p_account_holder: parsed.data.accountHolder,
      p_account_number: parsed.data.accountNumber,
      p_contact_phone: parsed.data.contactPhone,
    });
    if (error) throw new Error(error.message);
    return NextResponse.json(data);
  } catch (error) {
    return handleApiError(error);
  }
}
