import test from 'node:test';
import assert from 'node:assert/strict';

import { nextFlashMode, frameLooksDark, shouldSimulateFlash } from '../../app/static/js/flash-control.js';

test('flash mode cycles through auto, on and off', () => {
  assert.equal(nextFlashMode('auto'), 'on');
  assert.equal(nextFlashMode('on'), 'off');
  assert.equal(nextFlashMode('off'), 'auto');
});

test('automatic screen flash only triggers for a dark preview frame', () => {
  assert.equal(frameLooksDark(new Uint8ClampedArray([25, 25, 25, 255])), true);
  assert.equal(frameLooksDark(new Uint8ClampedArray([220, 220, 220, 255])), false);
  assert.equal(shouldSimulateFlash('on'), true);
  assert.equal(shouldSimulateFlash('off'), false);
});
