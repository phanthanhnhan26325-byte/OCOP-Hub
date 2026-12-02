import { NextRequest, NextResponse } from 'next/server';
import { z } from 'zod';
import { handleApiError, requireAuth } from '@/lib/rbac';
import { supabaseServer } from '@/lib/supabase/server';
import { getVietnameseAddressNames } from '@/modules/orders/vietnam-address';
import { calculateShippingFee } from '@/modules/orders/shipping-policy';

const previewSchema = z.object({
  provinceCode: z.string().regex(/^\d{2}$/),
  communeCode: z.string().regex(/^\d{5}$/),
  selectedCartItemIds: z.array(z.string().uuid()).min(1),
});

export async function POST(request: NextRequest) {
  try {
    const user = await requireAuth();
    const parsed = previewSchema.safeParse(await request.json());
    if (!parsed.success || !getVietnameseAddressNames(parsed.data.provinceCode, parsed.data.communeCode)) {
      return NextResponse.json({ error: { code: 'INVALID_ADDRESS', message: 'Vui lòng chọn tỉnh/thành phố và xã/phường hợp lệ.' } }, { status: 400 });
    }

    const db = await supabaseServer();
    const { data: items, error } = await db
      .from('cart_items')
      .select('id, qty, product_id, variant_id, product_variants(id, price, label), products(id, name, price, partner_id, partner_profiles(business_name))')
      .eq('cart_id', (await db.from('carts').select('id').eq('customer_id', user.id).maybeSingle()).data?.id ?? '')
      .in('id', parsed.data.selectedCartItemIds);
    if (error) throw new Error(error.message);
    if ((items ?? []).length !== new Set(parsed.data.selectedCartItemIds).size) {
      return NextResponse.json({ error: { code: 'INVALID_CART_SELECTION', message: 'Giỏ hàng đã thay đổi, vui lòng kiểm tra lại.' } }, { status: 400 });
    }

    type PreviewGroup = { partnerId: string; partnerName: string; items: { name: string; qty: number; price: number; total: number }[]; subtotal: number };
    const groups = new Map<string, PreviewGroup>();
    for (const item of items ?? []) {
      const product = Array.isArray(item.products) ? item.products[0] : item.products;
      const variant = Array.isArray(item.product_variants) ? item.product_variants[0] : item.product_variants;
      if (!product) continue;
      const price = Number(variant?.price ?? product.price);
      const partnerId = product.partner_id;
      const partner = Array.isArray(product.partner_profiles) ? product.partner_profiles[0] : product.partner_profiles;
      const group: PreviewGroup = groups.get(partnerId) ?? { partnerId, partnerName: partner?.business_name ?? 'Doanh nghiệp', items: [], subtotal: 0 };
      const total = price * item.qty;
      group.items.push({ name: `${product.name}${variant?.label ? ` (${variant.label})` : ''}`, qty: item.qty, price, total });
      group.subtotal += total;
      groups.set(partnerId, group);
    }
    const result = [...groups.values()].map(group => {
      const shippingFee = calculateShippingFee(group.subtotal, parsed.data.provinceCode);
      return { ...group, shippingFee, total: group.subtotal + shippingFee, freeShipping: shippingFee === 0 && group.subtotal > 300_000 };
    });
    return NextResponse.json({ groups: result, subtotal: result.reduce((sum, group) => sum + group.subtotal, 0), shippingFee: result.reduce((sum, group) => sum + group.shippingFee, 0), total: result.reduce((sum, group) => sum + group.total, 0) });
  } catch (error) {
    return handleApiError(error);
  }
}
