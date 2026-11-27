import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';
import ts from 'typescript';

const require = createRequire(import.meta.url);
const source = readFileSync(new URL('../src/modules/payments/providers/index.ts', import.meta.url), 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: {
    module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2022,
    esModuleInterop: true,
  },
}).outputText;

function loadProviders(sepayConfig) {
  const testModule = { exports: {} };
  const modules = {
    'node:crypto': require('node:crypto'),
    '@/lib/env': {
      env: {
        APP_URL: 'http://localhost:3000',
        PAYMENT_WEBHOOK_SECRET: 'mock-secret',
        SEPAY_ENV: sepayConfig.environment,
        SEPAY_MERCHANT_ID: sepayConfig.merchantId,
        SEPAY_SECRET_KEY: sepayConfig.secretKey,
      },
    },
    'sepay-pg-node': require('sepay-pg-node'),
  };
  vm.runInNewContext(compiled, {
    module: testModule,
    exports: testModule.exports,
    URL,
    require: name => {
      if (!(name in modules)) throw new Error(`Unexpected import: ${name}`);
      return modules[name];
    },
  });
  return testModule.exports;
}

test('SePay provider creates a sandbox form signed by the SDK without exposing its secret', async () => {
  const config = {
    environment: 'sandbox',
    merchantId: 'SP-TEST-123',
    secretKey: 'test-secret-not-for-output',
  };
  const { getProvider } = loadProviders(config);
  const paymentId = '00000000-0000-4000-8000-000000000001';
  const result = await getProvider('sepay').create({
    paymentId,
    amount: 125000,
    orderCode: 'OCOP-TEST-1',
    returnUrl: `http://localhost:3000/payment/result?paymentId=${paymentId}`,
  });

  assert.equal(result.redirectUrl, `http://localhost:3000/pay/sepay/${paymentId}`);
  assert.ok(result.checkoutForm.action.startsWith('https://pay-sandbox.sepay.vn/'));
  assert.notEqual(result.checkoutForm.fields.order_invoice_number, paymentId);
  assert.match(result.checkoutForm.fields.order_invoice_number, /^[0-9a-f-]{36}$/i);
  assert.equal(result.checkoutForm.fields.order_amount, 125000);
  assert.equal(result.checkoutForm.fields.currency, 'VND');
  assert.equal(result.checkoutForm.fields.payment_method, 'BANK_TRANSFER');
  assert.equal(typeof result.checkoutForm.fields.signature, 'string');
  assert.equal(result.checkoutForm.fieldOrder[0], 'merchant');
  assert.deepEqual([...result.checkoutForm.fieldOrder], Object.keys(result.checkoutForm.fields));
  const { SePayPgClient } = require('sepay-pg-node');
  const client = new SePayPgClient({
    env: config.environment,
    merchant_id: config.merchantId,
    secret_key: config.secretKey,
  });
  assert.equal(
    result.checkoutForm.fields.signature,
    client.checkout.signFields(result.checkoutForm.fields),
  );
  const rehydratedFields = Object.fromEntries(
    [...Object.entries(result.checkoutForm.fields)].reverse(),
  );
  const restoredOrder = Object.fromEntries(
    result.checkoutForm.fieldOrder.map(name => [name, rehydratedFields[name]]),
  );
  assert.equal(
    result.checkoutForm.fields.signature,
    client.checkout.signFields(restoredOrder),
  );
  const retryResult = await getProvider('sepay').create({
    paymentId,
    amount: 125000,
    orderCode: 'OCOP-TEST-1',
    returnUrl: `http://localhost:3000/payment/result?paymentId=${paymentId}`,
  });
  assert.notEqual(
    retryResult.checkoutForm.fields.order_invoice_number,
    result.checkoutForm.fields.order_invoice_number,
  );
  assert.ok(!JSON.stringify(result.checkoutForm.fields).includes(config.secretKey));
});

test('SePay provider fails clearly when merchant credentials are missing', async () => {
  const { getProvider } = loadProviders({
    environment: 'sandbox',
    merchantId: '',
    secretKey: '',
  });
  await assert.rejects(
    () => getProvider('sepay').create({
      paymentId: '00000000-0000-4000-8000-000000000001',
      amount: 1000,
      orderCode: 'OCOP-TEST-2',
      returnUrl: 'http://localhost:3000/payment/result',
    }),
    /Missing SEPAY_MERCHANT_ID or SEPAY_SECRET_KEY/,
  );
});
