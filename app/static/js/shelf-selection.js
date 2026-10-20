import { t } from './i18n.js';

export function orderedRolls(rolls, order) {
  const ranks = new Map(order.map((id, i) => [String(id), i]));
  return [...rolls].sort((a, b) => (ranks.get(String(a.id)) ?? Infinity) - (ranks.get(String(b.id)) ?? Infinity));
}
export function moveRolls(order, selected, target, after = false) {
  const moving = order.filter(id => selected.has(String(id)));
  if (!moving.length || selected.has(String(target))) return order;
  const rest = order.filter(id => !selected.has(String(id)));
  const index = rest.findIndex(id => String(id) === String(target));
  if (index < 0) return order;
  rest.splice(index + Number(after), 0, ...moving);
  return rest;
}

export function mountShelfSelection({ page, shelf, getRolls, getVisible, render }) {
  let order;
  try { order = JSON.parse(localStorage.getItem('shelf.order') || '[]'); } catch { order = []; }
  if (!Array.isArray(order)) order = [];
  const selected = new Set();
  let selecting = false, hold = null, gesture = null, ghost = null, suppressUntil = 0, scrollFrame = null;
  const selectButton = document.createElement('button');
  selectButton.className = 'shelf-select-button'; selectButton.textContent = t('select');
  page.querySelector('#viewToggle').before(selectButton);
  const toolbar = document.createElement('div');
  toolbar.className = 'shelf-selection-toolbar ifc-glass-surface'; toolbar.hidden = true;
  toolbar.innerHTML = `<div><span role="status" aria-live="polite"></span><button data-action="all">${t('shelfSelectAll')}</button></div>
    <div><button data-action="before">← ${t('shelfMoveBefore')}</button><button data-action="after">${t('shelfMoveAfter')} →</button></div>`;
  shelf.before(toolbar);
  const status = document.createElement('span'); status.className = 'shelf-sr-only'; status.setAttribute('role','status'); page.append(status);
  const completeOrder = () => orderedRolls(getRolls(), order).map(r => String(r.id));
  function paint() {
    toolbar.hidden = !selecting;
    selectButton.textContent = t(selecting ? 'done' : 'select');
    shelf.classList.toggle('shelf-selecting', selecting);
    toolbar.querySelector('[role=status]').textContent = t('selectedRollCount').replace('{n}', selected.size);
    toolbar.querySelectorAll('[data-action=before],[data-action=after]').forEach(b => b.disabled = !selected.size);
    shelf.querySelectorAll('[data-roll-id]').forEach(n => {
      const on = selected.has(n.dataset.rollId);
      n.classList.toggle('shelf-roll-selected', selecting && on);
      n.setAttribute('aria-pressed', String(selecting && on));
    });
  }
  function reset() { cancel(); selected.clear(); selecting = false; paint(); }
  selectButton.onclick = () => { if (selecting) reset(); else { selecting = true; paint(); } };
  function save(next) {
    order = next;
    localStorage.setItem('shelf.order', JSON.stringify(order));
    status.textContent = t('shelfOrderSaved'); render(); paint();
  }
  toolbar.querySelector('[data-action=all]').onclick = () => { getVisible().forEach(r => selected.add(String(r.id))); paint(); };
  toolbar.querySelectorAll('[data-action=before],[data-action=after]').forEach(button => button.onclick = () => {
    const ids = getVisible().map(r => String(r.id)), positions = ids.map((id,i) => selected.has(id) ? i : -1).filter(i => i >= 0);
    if (!positions.length) return;
    const after = button.dataset.action === 'after';
    const target = ids[after ? positions.at(-1) + 1 : positions[0] - 1];
    if (target) save(moveRolls(completeOrder(), selected, target, after));
  });
  function bind(node, roll, navigate, primary = true) {
    node.dataset.rollId = String(roll.id); node.classList.add('shelf-roll-target');
    node.setAttribute('role','button'); node.tabIndex = primary ? 0 : -1;
    node.setAttribute('aria-label', `${roll.name}. ${t('shelfGestureHint')}`);
    if (primary) node.classList.add('shelf-roll-primary');
    node.onclick = event => {
      if (Date.now() < suppressUntil) { event.preventDefault(); return; }
      if (!selecting) return navigate();
      const id = String(roll.id); selected.has(id) ? selected.delete(id) : selected.add(id); paint();
    };
    node.onkeydown = event => {
      if (event.key === ' ' || event.key === 'Enter') {
        event.preventDefault();
        if (event.key === ' ' && !selecting) selecting = true;
        node.click();
      }
    };
  }
  function cancel() {
    clearTimeout(hold); hold = null;
    cancelAnimationFrame(scrollFrame); scrollFrame = null;
    if (gesture) { try { shelf.releasePointerCapture(gesture.pointerId); } catch {} }
    gesture = null; ghost?.remove(); ghost = null;
    shelf.classList.remove('shelf-dragging');
    shelf.querySelectorAll('.shelf-drop-before,.shelf-drop-after').forEach(n => n.classList.remove('shelf-drop-before','shelf-drop-after'));
  }
  function findDrop(x, y) {
    shelf.querySelectorAll('.shelf-drop-before,.shelf-drop-after').forEach(n => n.classList.remove('shelf-drop-before','shelf-drop-after'));
    const target = document.elementFromPoint(x, y)?.closest('[data-roll-id]');
    if (!target || !shelf.contains(target) || selected.has(target.dataset.rollId)) { gesture.target = null; return; }
    const rect = target.getBoundingClientRect();
    const list = !!target.closest('.shelf-list');
    gesture.after = list ? y > rect.top + rect.height / 2 : x > rect.left + rect.width / 2;
    gesture.target = target.dataset.rollId;
    target.classList.add(gesture.after ? 'shelf-drop-after' : 'shelf-drop-before');
  }
  function autoScroll() {
    if (!gesture?.dragging) return;
    const rect = shelf.getBoundingClientRect(), y = gesture.y;
    const delta = y < rect.top + 48 ? -8 : y > rect.bottom - 48 ? 8 : 0;
    if (delta) { shelf.scrollTop += delta; findDrop(gesture.x, y); }
    scrollFrame = requestAnimationFrame(autoScroll);
  }
  shelf.addEventListener('pointerdown', event => {
    if (!event.isPrimary || event.button !== 0) return;
    const target = event.target.closest('[data-roll-id]');
    if (!target) return;
    gesture = { id:target.dataset.rollId, pointerId:event.pointerId, startX:event.clientX, startY:event.clientY, x:event.clientX, y:event.clientY, active:false, dragging:false };
    hold = setTimeout(() => {
      if (!gesture) return;
      gesture.active = true; selecting = true; selected.add(gesture.id); suppressUntil = Date.now() + 700;
      paint(); navigator.vibrate?.(12);
      try { shelf.setPointerCapture(event.pointerId); } catch {}
    }, 430);
  });
  shelf.addEventListener('pointermove', event => {
    if (!gesture || event.pointerId !== gesture.pointerId) return;
    gesture.x = event.clientX; gesture.y = event.clientY;
    const distance = Math.hypot(event.clientX-gesture.startX,event.clientY-gesture.startY);
    if (!gesture.active) { if (distance > 9) cancel(); return; }
    event.preventDefault();
    if (!gesture.dragging && distance > 10) {
      gesture.dragging = true;
      // A lightweight visual follows the pointer; real order changes only on drop.
      const source = shelf.querySelector(`.shelf-roll-primary[data-roll-id="${gesture.id}"]`);
      ghost = source.cloneNode(true); ghost.className = 'shelf-drag-ghost'; ghost.removeAttribute('tabindex'); ghost.setAttribute('aria-hidden','true');
      ghost.style.width = Math.min(source.getBoundingClientRect().width,150) + 'px';
      document.body.append(ghost); shelf.classList.add('shelf-dragging'); autoScroll();
    }
    if (ghost) { ghost.style.transform = `translate(${event.clientX - 50}px,${event.clientY - 60}px)`; findDrop(event.clientX,event.clientY); }
  });
  // Scrolling works before the hold is recognized; afterwards dragging owns the touch.
  shelf.addEventListener('touchmove', e => { if (gesture?.active) e.preventDefault(); }, { passive:false });
  shelf.addEventListener('pointerup', event => {
    if (!gesture || event.pointerId !== gesture.pointerId) return;
    const { active, dragging, target, after } = gesture;
    if (active) suppressUntil = Date.now() + 450;
    const next = dragging && target ? moveRolls(completeOrder(), selected, target, after) : null;
    cancel(); if (next) save(next); else paint();
  });
  shelf.addEventListener('pointercancel', cancel);
  shelf.addEventListener('contextmenu', e => { if (e.target.closest('[data-roll-id]')) e.preventDefault(); });
  const escape = e => { if (e.key === 'Escape' && selecting) { e.preventDefault(); reset(); } };
  document.addEventListener('keydown', escape);
  window.addEventListener('hashchange', () => { cancel(); document.removeEventListener('keydown', escape); }, { once:true });
  return { bind, paint, reset, sorted: rolls => orderedRolls(rolls,order), isDragging: () => !!gesture?.active };
}
