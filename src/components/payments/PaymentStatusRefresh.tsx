'use client';

import { useEffect } from 'react';
import { useRouter } from 'next/navigation';

export function PaymentStatusRefresh({ active }: { active: boolean }) {
  const router = useRouter();

  useEffect(() => {
    if (!active) return;

    let attempts = 0;
    const timer = window.setInterval(() => {
      attempts += 1;
      router.refresh();
      if (attempts >= 20) window.clearInterval(timer);
    }, 3_000);

    return () => window.clearInterval(timer);
  }, [active, router]);

  if (!active) return null;

  return (
    <p role="status" className="mt-2 text-sm text-slate-500">
      Đang chờ cổng thanh toán xác nhận. Trang sẽ tự cập nhật trong khoảng 1 phút.
    </p>
  );
}
