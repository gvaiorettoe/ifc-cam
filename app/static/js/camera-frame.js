// Web zoom is a center crop of one camera feed, not an optical lens switch.
export function cameraCrop(width, height, zoom = 1) {
  const scale = Math.max(1, Number.isFinite(zoom) ? zoom : 1);
  if (width <= 0 || height <= 0) throw new Error('Camera frame is not ready');
  const w = width / scale, h = height / scale;
  return { x: (width - w) / 2, y: (height - h) / 2, width: w, height: h };
}
export function drawCameraFrame(ctx, video, zoom = 1) {
  const crop = cameraCrop(video.videoWidth, video.videoHeight, zoom);
  ctx.drawImage(video, crop.x, crop.y, crop.width, crop.height, 0, 0, ctx.canvas.width, ctx.canvas.height);
}
