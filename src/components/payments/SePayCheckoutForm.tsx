'use client';

import { useEffect, useRef } from 'react';

export function SePayCheckoutForm({
  action,
  fields,
  fieldOrder,
}: {
  action: string;
  fields: Record<string, string | number>;
  fieldOrder: string[];
}) {
  const formRef = useRef<HTMLFormElement>(null);

  useEffect(() => {
    formRef.current?.requestSubmit();
  }, []);

  return (
    <div className="mx-auto max-w-lg px-4 py-16 text-center">
      <div className="rounded-2xl border border-slate-200 bg-white p-8 shadow-sm">
        <h1 className="text-xl font-bold">Đang chuyển đến SePay</h1>
        <p className="mt-2 text-sm text-slate-600">
          Nếu trang thanh toán không tự mở, hãy bấm nút bên dưới.
        </p>
        <form ref={formRef} action={action} method="post" className="mt-6">
          {fieldOrder.map((name) => (
            <input key={name} type="hidden" name={name} value={String(fields[name])} />
          ))}
          <button
            type="submit"
            className="rounded-lg bg-emerald-600 px-5 py-3 font-medium text-white hover:bg-emerald-700"
          >
            Tiếp tục thanh toán
          </button>
        </form>
      </div>
    </div>
  );
}
