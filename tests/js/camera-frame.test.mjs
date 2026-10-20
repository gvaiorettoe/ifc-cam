import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cameraCrop, drawCameraFrame } from '../../app/static/js/camera-frame.js';
test('digital zoom keeps the central composition in portrait and landscape frames', () => {
  assert.deepEqual(cameraCrop(640,480,2),{x:160,y:120,width:320,height:240});
  assert.deepEqual(cameraCrop(480,640,4),{x:180,y:240,width:120,height:160});
  assert.deepEqual(cameraCrop(640,480,.5),{x:0,y:0,width:640,height:480});
  assert.throws(()=>cameraCrop(0,480,1));
});
test('saved frame samples the cropped source and preserves output dimensions', () => {
  const calls=[],video={videoWidth:640,videoHeight:480};
  const ctx={canvas:{width:160,height:120},drawImage:(...args)=>calls.push(args)};
  drawCameraFrame(ctx,video,2);
  assert.deepEqual(calls[0],[video,160,120,320,240,0,0,160,120]);
});
