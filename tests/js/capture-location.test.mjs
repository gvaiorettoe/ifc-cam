import test from 'node:test';
import assert from 'node:assert/strict';

async function loadLocation() {
  let setting = null;
  let calls = 0;
  let lookupCalls = 0;
  globalThis.localStorage = {
    getItem: () => setting,
    setItem: (_key, value) => { setting = value; },
  };
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: {
    language: 'zh-CN',
    geolocation: { getCurrentPosition(success) { calls++; success({ coords: { latitude: 31, longitude: 121 } }); } },
  } });
  globalThis.fetch = async () => { lookupCalls++; return { ok: true, json: async () => ({ city: '上海' }) }; };
  const module = await import(`../../app/static/js/capture-location.js?test=${Math.random()}`);
  return { module, calls: () => calls, lookupCalls: () => lookupCalls };
}

test('location uses the system permission on entry, and an explicit app opt-out skips it', async () => {
  const { module: location, calls } = await loadLocation();
  assert.equal(location.locationEnabled(), true);
  assert.equal(await location.captureLocation(), null);
  assert.equal(calls(), 0);
  location.setCaptureLocationEnabled(false);
  await location.prepareCaptureLocation();
  assert.equal(location.locationEnabled(), false);
  assert.equal(calls(), 0);
});

test('one entry request is shared by subsequent shots', async () => {
  const { module: location, calls, lookupCalls } = await loadLocation();
  location.setCaptureLocationEnabled(true);
  await location.prepareCaptureLocation();
  assert.equal(calls(), 1);
  assert.deepEqual(await location.captureLocation(), { lat: 31, lng: 121, location_name: '上海' });
  await location.captureLocation();
  await location.prepareCaptureLocation();
  assert.equal(calls(), 1);
  assert.equal(lookupCalls(), 1);
});

test('a rejected entry request is not retried by shooting', async () => {
  const { module: location, calls } = await loadLocation();
  let rejectedCalls = 0;
  navigator.geolocation.getCurrentPosition = (_success, failure) => {
    rejectedCalls++;
    failure(new Error('denied'));
  };
  location.setCaptureLocationEnabled(true);
  await location.prepareCaptureLocation();
  assert.equal(await location.captureLocation(), null);
  assert.equal(await location.captureLocation(), null);
  assert.equal(calls(), 0);
  assert.equal(rejectedCalls, 1);
});

test('a browser denial is not requested again on a fresh entry', async () => {
  const { module: location, calls } = await loadLocation();
  navigator.permissions = { query: async () => ({ state: 'denied' }) };
  await location.prepareCaptureLocation();
  assert.equal(await location.captureLocation(), null);
  assert.equal(calls(), 0);
});
