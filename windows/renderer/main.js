'use strict';

(() => {
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const EVERY_LABELS = {
    900: '15 minutes',
    1800: '30 minutes',
    3600: 'hour',
    7200: '2 hours',
    10800: '3 hours',
  };
  const THEME_CYCLE = ['system', 'dark', 'light'];
  const THEME_NAMES = {
    system: 'Match system',
    dark: 'Dark',
    light: 'Light',
  };
  const DEFAULT_IDLE_LOOP = [9, 9, 9, 9, 11, 12, 11, 12, 9, 9, 10, 10, 10, 9];
  const TAB_ORDER = ['tasks', 'archive', 'studio', 'settings'];

  const $ = (sel) => document.querySelector(sel);

  // DOM refs
  const snoozeWrap = $('#snoozeWrap');
  const snoozeBtn = $('#snoozeBtn');
  const snoozeLabel = $('#snoozeLabel');
  const snoozeMenu = $('#snoozeMenu');
  const snoozeResume = $('#snoozeResume');
  const themeToggleBtn = $('#themeToggleBtn');
  const themeIcon = $('#themeIcon');
  const openBadge = $('#openBadge');

  const recoveryBanner = $('#recoveryBanner');
  const recoveryText = $('#recoveryText');
  const recoveryDismiss = $('#recoveryDismiss');

  const tabButtons = Array.from(document.querySelectorAll('.tab'));
  const panels = {
    tasks: $('#panel-tasks'),
    archive: $('#panel-archive'),
    studio: $('#panel-studio'),
    settings: $('#panel-settings'),
  };

  const everyEl = $('#every');
  const countEl = $('#count');
  const nextEl = $('#next');
  const heroActionBtn = $('#heroActionBtn');
  const heroCat = $('#heroCat');
  const idleEl = $('#idle');
  const petHearts = $('#petHearts');

  const addForm = $('#addForm');
  const addIn = $('#addIn');
  const addPriority = $('#addPriority');
  const addPrioDot = $('#addPrioDot');
  const addDue = $('#addDue');
  const clearDueBtn = $('#clearDueBtn');

  const filterButtons = Array.from(document.querySelectorAll('.filter-pill'));
  const fCountAll = $('#fCountAll');
  const fCountToday = $('#fCountToday');
  const fCountSched = $('#fCountSched');
  const searchToggle = $('#searchToggle');
  const searchWrap = $('#searchWrap');
  const searchIn = $('#searchIn');
  const searchClear = $('#searchClear');

  const listEl = $('#list');
  const archiveBar = $('#archiveBar');
  const archiveNowBtn = $('#archiveNowBtn');

  const archiveSearch = $('#archiveSearch');
  const archiveList = $('#archiveList');
  const clearArchiveBtn = $('#clearArchiveBtn');
  const clearArchiveConfirm = $('#clearArchiveConfirm');
  const clearArchiveYes = $('#clearArchiveYes');
  const clearArchiveNo = $('#clearArchiveNo');

  const studioCoatName = $('#studioCoatName');
  const previewCard = $('#previewCard');
  const previewBgImg = $('#previewBgImg');
  const previewSprite = $('#previewSprite');
  const sendCatBtn = $('#sendCatBtn');
  const checkInNowBtn = $('#checkInNowBtn');
  const soundTestBtn = $('#soundTestBtn');
  const swatchesEl = $('#swatches');
  const customRow = $('#customRow');
  const furIn = $('#furIn');
  const chestIn = $('#chestIn');
  let customCoatBtn = null;
  const bgSel = $('#bgSel');
  const thumbRow = $('#thumbRow');
  const thumbImg = $('#thumbImg');
  const pickImgRow = $('#pickImgRow');
  const pickImgBtn = $('#pickImgBtn');
  const changeImgBtn = $('#changeImgBtn');
  const removeImgBtn = $('#removeImgBtn');
  const imgError = $('#imgError');

  const themeSetBtns = Array.from(document.querySelectorAll('[data-theme-set]'));
  const everySel = $('#everySel');
  const popOnEl = $('#popOn');
  const checkInEl = $('#checkIn');
  const quietEnabledEl = $('#quietEnabled');
  const quietTimes = $('#quietTimes');
  const quietStartEl = $('#quietStart');
  const quietEndEl = $('#quietEnd');
  const pauseFullscreenEl = $('#pauseFullscreen');
  const soundEnabledEl = $('#soundEnabled');
  const hotkeyIn = $('#hotkeyIn');
  const hotkeySaveBtn = $('#hotkeySaveBtn');
  const hotkeyStatus = $('#hotkeyStatus');
  const hotkeyErrorEl = $('#hotkeyError');
  const openQuickAddBtn = $('#openQuickAddBtn');
  const loginEl = $('#login');
  const loginNote = $('#loginNote');
  const importModeBtns = Array.from(document.querySelectorAll('[data-import-mode]'));
  const exportBtn = $('#exportBtn');
  const importBtn = $('#importBtn');
  const openFolderBtn = $('#openFolderBtn');
  const backupStatus = $('#backupStatus');
  const appVersionEl = $('#appVersion');
  const openReleasesBtn = $('#openReleasesBtn');

  const toastEl = $('#toast');
  const toastMsg = $('#toastMsg');
  const toastUndo = $('#toastUndo');
  const toastDismiss = $('#toastDismiss');

  // Local UI state
  let st = null;
  let activeTab = 'tasks';
  let activeFilter = 'all';
  let searchQuery = '';
  let archiveQuery = '';
  let editingId = null;
  let dragId = null;
  let importMode = 'merge';
  let toastTimer = null;
  let lastCoatKey = '';
  let lastIconKey = '';
  let lastBgUrl = '';
  let bgBroken = false;
  let colorDebounceTimer = null;
  let emptyCatUrl = '';
  let previewCatUrl = '';
  let idleFrames = DEFAULT_IDLE_LOOP.slice();
  let idleIntervalMs = 450;
  let idleIdx = 0;
  let petActiveUntil = 0;
  let petStep = 0;
  const petFrames = [21, 10, 11, 12, 21, 9];
  const reducedMotionQuery = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null;

  function prefersReducedMotion() {
    return Boolean(reducedMotionQuery && reducedMotionQuery.matches);
  }

  function svgIcon(paths, className = 'ico') {
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '2');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    svg.setAttribute('aria-hidden', 'true');
    if (className) svg.setAttribute('class', className);
    for (const d of paths) {
      const p = document.createElementNS(SVG_NS, 'path');
      p.setAttribute('d', d);
      svg.appendChild(p);
    }
    return svg;
  }

  function todayDateKey() {
    const d = new Date();
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  }

  function dateKeyFromSec(sec) {
    if (typeof sec !== 'number' || !Number.isFinite(sec)) return todayDateKey();
    const d = new Date(sec * 1000);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  }

  function formatDateHeading(key) {
    const d = new Date();
    const effective = d.getHours() < 4 ? new Date(d.getFullYear(), d.getMonth(), d.getDate() - 1) : d;
    const today = `${effective.getFullYear()}-${String(effective.getMonth() + 1).padStart(2, '0')}-${String(effective.getDate()).padStart(2, '0')}`;
    if (key === today) return 'Today';
    const yest = new Date(effective.getFullYear(), effective.getMonth(), effective.getDate() - 1);
    const yestKey = `${yest.getFullYear()}-${String(yest.getMonth() + 1).padStart(2, '0')}-${String(yest.getDate()).padStart(2, '0')}`;
    if (key === yestKey) return 'Yesterday';
    const parts = String(key).split('-').map(Number);
    if (parts.length !== 3 || parts.some(Number.isNaN)) return key;
    const dt = new Date(parts[0], parts[1] - 1, parts[2]);
    return dt.toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: 'numeric' });
  }

  function formatShortDue(dueKey, todayKey) {
    if (dueKey === todayKey) return { text: 'Today', cls: 'due-today' };
    const parts = dueKey.split('-').map(Number);
    const dt = new Date(parts[0], parts[1] - 1, parts[2]);
    const nice = dt.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
    if (dueKey < todayKey) return { text: `Overdue · ${nice}`, cls: 'due-overdue' };
    return { text: nice, cls: '' };
  }

  function formatTimeFromSec(sec) {
    if (typeof sec !== 'number' || !Number.isFinite(sec)) return '';
    return new Date(sec * 1000).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' });
  }

  function resolvedTheme(s) {
    if (s.theme === 'dark' || s.theme === 'light') return s.theme;
    return s.systemDark ? 'dark' : 'light';
  }

  function updateThemeIcon(themeSetting) {
    while (themeIcon.firstChild) themeIcon.removeChild(themeIcon.firstChild);
    if (themeSetting === 'dark') {
      const p = document.createElementNS(SVG_NS, 'path');
      p.setAttribute('d', 'M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z');
      themeIcon.appendChild(p);
    } else if (themeSetting === 'light') {
      const c = document.createElementNS(SVG_NS, 'circle');
      c.setAttribute('cx', '12');
      c.setAttribute('cy', '12');
      c.setAttribute('r', '4');
      const p = document.createElementNS(SVG_NS, 'path');
      p.setAttribute(
        'd',
        'M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41'
      );
      themeIcon.appendChild(c);
      themeIcon.appendChild(p);
    } else {
      const r = document.createElementNS(SVG_NS, 'rect');
      r.setAttribute('x', '3');
      r.setAttribute('y', '4');
      r.setAttribute('width', '18');
      r.setAttribute('height', '12');
      r.setAttribute('rx', '2');
      const p = document.createElementNS(SVG_NS, 'path');
      p.setAttribute('d', 'M8 20h8M12 16v4');
      themeIcon.appendChild(r);
      themeIcon.appendChild(p);
    }
    const label = THEME_NAMES[themeSetting] || 'Match system';
    themeToggleBtn.setAttribute('aria-label', `Theme: ${label}. Click to cycle`);
    themeToggleBtn.title = `Theme: ${label}`;
  }

  function showToast(message, undoable = false) {
    if (toastTimer) clearTimeout(toastTimer);
    toastMsg.textContent = message;
    toastUndo.hidden = !undoable;
    toastEl.hidden = false;
    toastTimer = setTimeout(() => {
      toastEl.hidden = true;
      toastTimer = null;
    }, 5000);
  }

  function hideToast() {
    if (toastTimer) {
      clearTimeout(toastTimer);
      toastTimer = null;
    }
    toastEl.hidden = true;
  }

  function selectTab(tabId, focusButton = false) {
    if (!panels[tabId]) return;
    activeTab = tabId;
    for (const btn of tabButtons) {
      const selected = btn.dataset.tab === tabId;
      btn.setAttribute('aria-selected', String(selected));
      btn.setAttribute('tabindex', selected ? '0' : '-1');
      if (selected && focusButton) btn.focus();
    }
    for (const [id, el] of Object.entries(panels)) {
      el.hidden = id !== tabId;
    }
    if (tabId === 'studio' && st) {
      renderStudioPreview(st);
    }
  }

  function updateCountdownDisplay(info) {
    if (!info) return;
    const nowMs = Date.now();
    const snoozed = typeof info.snoozeUntil === 'number' && info.snoozeUntil > nowMs;
    const snoozeMin = snoozed ? Math.max(1, Math.ceil((info.snoozeUntil - nowMs) / 60000)) : 0;

    snoozeBtn.classList.toggle('active', snoozed);
    snoozeLabel.textContent = snoozed ? `${snoozeMin}m left` : 'Snooze';
    snoozeResume.disabled = !snoozed;

    const everyLabel = st ? EVERY_LABELS[st.every] || 'hour' : 'hour';
    if (!info.popOn) {
      everyEl.textContent = 'Pop-ups off';
      nextEl.textContent = 'The cat is resting.';
      heroActionBtn.textContent = 'Turn pop-ups on';
      heroActionBtn.dataset.action = 'resume-pop';
    } else if (snoozed) {
      everyEl.textContent = 'Snoozed';
      nextEl.textContent = `Snoozed for ${snoozeMin} min`;
      heroActionBtn.textContent = 'Resume now';
      heroActionBtn.dataset.action = 'resume-snooze';
    } else if (info.inQuietHours) {
      const end = st && st.quietHours ? st.quietHours.end : '08:00';
      everyEl.textContent = 'Quiet hours';
      nextEl.textContent = `Quiet hours until ${end}`;
      heroActionBtn.textContent = 'Send cat anyway';
      heroActionBtn.dataset.action = 'send-cat';
    } else {
      everyEl.textContent = `Cat every ${everyLabel}`;
      nextEl.textContent = `Next visit in ${info.minutesToNext} min`;
      heroActionBtn.textContent = 'Snooze 15m';
      heroActionBtn.dataset.action = 'snooze-15';
    }
  }

  function isItemVisible(item, todayKey) {
    if (activeFilter === 'today') {
      if (!item.due || item.due > todayKey) return false;
    } else if (activeFilter === 'scheduled') {
      if (!item.due) return false;
    }
    if (searchQuery) {
      if (!item.text.toLowerCase().includes(searchQuery.toLowerCase())) return false;
    }
    return true;
  }

  function renderEmptyState(container, message) {
    const box = document.createElement('div');
    box.className = 'empty-state';
    const cat = document.createElement('div');
    cat.className = 'empty-cat';
    cat.setAttribute('aria-hidden', 'true');
    if (emptyCatUrl) {
      cat.style.backgroundImage = `url("${emptyCatUrl}")`;
    }
    const p = document.createElement('p');
    p.textContent = message;
    box.appendChild(cat);
    box.appendChild(p);
    container.appendChild(box);
  }

  function makeEditForm(item) {
    const form = document.createElement('form');
    form.className = 'edit-form';

    const input = document.createElement('input');
    input.type = 'text';
    input.className = 'edit-in';
    input.maxLength = 300;
    input.value = item.text;
    input.setAttribute('aria-label', 'Edit task text');

    const actions = document.createElement('div');
    actions.className = 'edit-actions';

    const saveBtn = document.createElement('button');
    saveBtn.type = 'submit';
    saveBtn.className = 'btn primary sm';
    saveBtn.textContent = 'Save';

    const cancelBtn = document.createElement('button');
    cancelBtn.type = 'button';
    cancelBtn.className = 'btn ghost sm';
    cancelBtn.textContent = 'Cancel';
    cancelBtn.addEventListener('click', () => {
      editingId = null;
      if (st) renderTaskList(st);
    });

    actions.appendChild(saveBtn);
    actions.appendChild(cancelBtn);
    form.appendChild(input);
    form.appendChild(actions);

    input.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        editingId = null;
        if (st) renderTaskList(st);
      }
    });

    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      const val = input.value.trim();
      if (!val) {
        input.focus();
        return;
      }
      const res = await kat.update(item.id, { text: val });
      if (res && !res.ok) {
        showToast(res.error || 'Could not update task.', false);
        return;
      }
      editingId = null;
      if (st) renderTaskList(st);
    });

    requestAnimationFrame(() => {
      input.focus();
      input.select();
    });
    return form;
  }

  function orderedItems(items) {
    return [...items].sort((a, b) => {
      const oa = Number.isInteger(a.order) ? a.order : 0;
      const ob = Number.isInteger(b.order) ? b.order : 0;
      if (oa !== ob) return oa - ob;
      return (a.created || 0) - (b.created || 0);
    });
  }

  async function moveTaskBy(id, delta) {
    if (!st) return;
    const all = orderedItems(st.items);
    const idx = all.findIndex((it) => it.id === id);
    const nextIdx = idx + delta;
    if (idx === -1 || nextIdx < 0 || nextIdx >= all.length) return;
    const [moved] = all.splice(idx, 1);
    all.splice(nextIdx, 0, moved);
    await kat.reorder(all.map((it) => it.id));
  }

  function renderTaskList(s, fromState = false) {
    const todayKey = todayDateKey();
    const all = orderedItems(Array.isArray(s.items) ? s.items : []);
    const totalAll = all.length;
    const totalToday = all.filter((it) => it.due && it.due <= todayKey).length;
    const totalSched = all.filter((it) => Boolean(it.due)).length;

    fCountAll.textContent = String(totalAll);
    fCountToday.textContent = String(totalToday);
    fCountSched.textContent = String(totalSched);

    for (const btn of filterButtons) {
      btn.setAttribute('aria-pressed', String(btn.dataset.filter === activeFilter));
    }

    const visible = all.filter((it) => isItemVisible(it, todayKey));
    if (fromState && editingId) {
      const editingVisible = visible.some((it) => it.id === editingId);
      const editingRow = Array.from(listEl.querySelectorAll('.task-row')).find((r) => r.dataset.id === editingId);
      const activeEditInput = editingRow ? editingRow.querySelector('.edit-in') : null;
      if (editingVisible && activeEditInput) {
        archiveBar.hidden = !all.some((it) => it.done);
        return;
      }
      if (!editingVisible) {
        editingId = null;
      }
    }

    const focusedEdit = editingId && listEl.contains(document.activeElement);
    const prevEditVal =
      focusedEdit && document.activeElement.classList.contains('edit-in') ? document.activeElement.value : null;

    while (listEl.firstChild) listEl.removeChild(listEl.firstChild);

    if (visible.length === 0) {
      const msg =
        totalAll === 0
          ? 'Nothing here yet. Type a task above and press Enter.'
          : 'No tasks match your current filter or search.';
      renderEmptyState(listEl, msg);
      archiveBar.hidden = !all.some((it) => it.done);
      return;
    }

    const canReorder = activeFilter === 'all' && !searchQuery;

    visible.forEach((item, idx) => {
      const row = document.createElement('div');
      row.className = `task-row${item.done ? ' done' : ''}${item.priority === 'high' ? ' prio-high' : ''}`;
      row.setAttribute('role', 'listitem');
      row.dataset.id = item.id;
      if (canReorder) {
        row.draggable = editingId !== item.id;
        row.addEventListener('dragstart', (e) => {
          dragId = item.id;
          row.classList.add('dragging');
          if (e.dataTransfer) {
            e.dataTransfer.effectAllowed = 'move';
            e.dataTransfer.setData('text/plain', item.id);
          }
        });
        row.addEventListener('dragend', () => {
          dragId = null;
          row.classList.remove('dragging');
          for (const el of listEl.querySelectorAll('.drag-over')) el.classList.remove('drag-over');
        });
        row.addEventListener('dragover', (e) => {
          if (!dragId || dragId === item.id) return;
          e.preventDefault();
          row.classList.add('drag-over');
        });
        row.addEventListener('dragleave', () => {
          row.classList.remove('drag-over');
        });
        row.addEventListener('drop', async (e) => {
          e.preventDefault();
          row.classList.remove('drag-over');
          const fromId = dragId || (e.dataTransfer ? e.dataTransfer.getData('text/plain') : '');
          if (!fromId || fromId === item.id) return;
          const ordered = orderedItems(st.items);
          const fromIdx = ordered.findIndex((x) => x.id === fromId);
          const toIdx = ordered.findIndex((x) => x.id === item.id);
          if (fromIdx === -1 || toIdx === -1) return;
          const [moved] = ordered.splice(fromIdx, 1);
          ordered.splice(toIdx, 0, moved);
          dragId = null;
          await kat.reorder(ordered.map((x) => x.id));
        });
      }

      row.addEventListener('keydown', (e) => {
        if (!canReorder || editingId === item.id) return;
        if (e.altKey && e.key === 'ArrowUp') {
          e.preventDefault();
          moveTaskBy(item.id, -1);
        } else if (e.altKey && e.key === 'ArrowDown') {
          e.preventDefault();
          moveTaskBy(item.id, 1);
        }
      });

      const moveCol = document.createElement('div');
      moveCol.className = 'move-col';
      const upBtn = document.createElement('button');
      upBtn.type = 'button';
      upBtn.className = 'move-btn';
      upBtn.disabled = !canReorder || idx === 0;
      upBtn.setAttribute('aria-label', `Move up: ${item.text}`);
      upBtn.title = 'Move up (Alt+Up)';
      upBtn.appendChild(svgIcon(['M6 15l6-6 6 6'], ''));
      upBtn.addEventListener('click', () => moveTaskBy(item.id, -1));

      const downBtn = document.createElement('button');
      downBtn.type = 'button';
      downBtn.className = 'move-btn';
      downBtn.disabled = !canReorder || idx === visible.length - 1;
      downBtn.setAttribute('aria-label', `Move down: ${item.text}`);
      downBtn.title = 'Move down (Alt+Down)';
      downBtn.appendChild(svgIcon(['M6 9l6 6 6-6'], ''));
      downBtn.addEventListener('click', () => moveTaskBy(item.id, 1));

      moveCol.appendChild(upBtn);
      moveCol.appendChild(downBtn);

      const chk = document.createElement('button');
      chk.type = 'button';
      chk.className = 'chk';
      chk.setAttribute('aria-pressed', String(Boolean(item.done)));
      chk.setAttribute('aria-label', `${item.done ? 'Mark incomplete' : 'Mark complete'}: ${item.text}`);
      chk.appendChild(svgIcon(['M4 12.5l5 5L20 6.5'], ''));
      chk.addEventListener('click', async () => {
        const res = await kat.toggle(item.id);
        if (window.KatSfx) window.KatSfx.play(res && res.done ? 'complete' : 'check');
      });

      row.appendChild(moveCol);
      row.appendChild(chk);

      if (editingId === item.id) {
        const form = makeEditForm(item);
        if (prevEditVal !== null) {
          form.querySelector('.edit-in').value = prevEditVal;
        }
        row.appendChild(form);
      } else {
        const body = document.createElement('div');
        body.className = 'task-body';

        const textEl = document.createElement('span');
        textEl.className = 'task-text';
        textEl.textContent = item.text;
        textEl.title = 'Double-click to edit';
        textEl.addEventListener('dblclick', () => {
          editingId = item.id;
          renderTaskList(st);
        });
        body.appendChild(textEl);

        const chips = [];
        if (item.priority === 'high') {
          const chip = document.createElement('span');
          chip.className = 'chip high';
          const dot = document.createElement('span');
          dot.className = 'prio-dot';
          dot.dataset.priority = 'high';
          dot.setAttribute('aria-hidden', 'true');
          chip.appendChild(dot);
          chip.appendChild(document.createTextNode('High'));
          chips.push(chip);
        } else if (item.priority === 'none') {
          const chip = document.createElement('span');
          chip.className = 'chip low';
          const dot = document.createElement('span');
          dot.className = 'prio-dot';
          dot.dataset.priority = 'none';
          dot.setAttribute('aria-hidden', 'true');
          chip.appendChild(dot);
          chip.appendChild(document.createTextNode('Low'));
          chips.push(chip);
        }

        if (item.due) {
          const info = formatShortDue(item.due, todayKey);
          const chip = document.createElement('span');
          chip.className = `chip ${info.cls}`.trim();
          chip.textContent = info.text;
          chips.push(chip);
        }

        if (chips.length > 0) {
          const chipRow = document.createElement('div');
          chipRow.className = 'task-chips';
          for (const c of chips) chipRow.appendChild(c);
          body.appendChild(chipRow);
        }

        const actions = document.createElement('div');
        actions.className = 'row-actions';

        const editBtn = document.createElement('button');
        editBtn.type = 'button';
        editBtn.className = 'icon-btn tiny';
        editBtn.setAttribute('aria-label', `Edit: ${item.text}`);
        editBtn.title = 'Edit task';
        editBtn.appendChild(svgIcon(['M12 20h9', 'M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z']));
        editBtn.addEventListener('click', () => {
          editingId = item.id;
          renderTaskList(st);
        });

        const delBtn = document.createElement('button');
        delBtn.type = 'button';
        delBtn.className = 'icon-btn tiny danger';
        delBtn.setAttribute('aria-label', `Delete: ${item.text}`);
        delBtn.title = 'Delete task';
        delBtn.appendChild(svgIcon(['M3 6h18', 'M8 6V4h8v2', 'M19 6l-1 14H6L5 6']));
        delBtn.addEventListener('click', async () => {
          const res = await kat.remove(item.id);
          if (res && res.ok) showToast('Task deleted', true);
        });

        actions.appendChild(editBtn);
        actions.appendChild(delBtn);

        row.appendChild(body);
        row.appendChild(actions);
      }

      listEl.appendChild(row);
    });

    archiveBar.hidden = !all.some((it) => it.done);
  }

  function renderArchive(s) {
    const raw = Array.isArray(s.archive) ? s.archive : [];
    const filtered = raw
      .filter((it) => !archiveQuery || it.text.toLowerCase().includes(archiveQuery.toLowerCase()))
      .sort((a, b) => (b.completedAt || 0) - (a.completedAt || 0));

    clearArchiveBtn.disabled = raw.length === 0;
    while (archiveList.firstChild) archiveList.removeChild(archiveList.firstChild);

    if (filtered.length === 0) {
      const msg =
        raw.length === 0
          ? 'Completed tasks move here on the cat’s next visit.'
          : 'No archived tasks match your search.';
      renderEmptyState(archiveList, msg);
      return;
    }

    const groups = new Map();
    for (const item of filtered) {
      const dk = dateKeyFromSec(item.completedAt);
      if (!groups.has(dk)) groups.set(dk, []);
      groups.get(dk).push(item);
    }

    for (const [dk, entries] of groups.entries()) {
      const section = document.createElement('div');
      section.className = 'archive-group';

      const heading = document.createElement('h3');
      heading.className = 'archive-date';
      heading.textContent = formatDateHeading(dk);
      section.appendChild(heading);

      for (const entry of entries) {
        const row = document.createElement('div');
        row.className = 'archive-row';

        const body = document.createElement('div');
        body.className = 'archive-body';

        const textEl = document.createElement('span');
        textEl.className = 'archive-text';
        textEl.textContent = entry.text;

        const meta = document.createElement('span');
        meta.className = 'archive-meta';
        meta.textContent = `Done at ${formatTimeFromSec(entry.completedAt)}`;

        body.appendChild(textEl);
        body.appendChild(meta);

        const restoreBtn = document.createElement('button');
        restoreBtn.type = 'button';
        restoreBtn.className = 'btn ghost sm';
        restoreBtn.textContent = 'Restore';
        restoreBtn.setAttribute('aria-label', `Restore: ${entry.text}`);
        restoreBtn.addEventListener('click', async () => {
          const res = await kat.restoreArchived(entry.id);
          if (res && res.ok) showToast('Task restored');
          else if (res && !res.ok) showToast(res.error || 'Could not restore task.', false);
        });

        const delBtn = document.createElement('button');
        delBtn.type = 'button';
        delBtn.className = 'icon-btn tiny danger';
        delBtn.setAttribute('aria-label', `Delete permanently: ${entry.text}`);
        delBtn.title = 'Delete permanently';
        delBtn.appendChild(svgIcon(['M3 6h18', 'M8 6V4h8v2', 'M19 6l-1 14H6L5 6']));
        delBtn.addEventListener('click', () => kat.deleteArchived(entry.id));

        row.appendChild(body);
        row.appendChild(restoreBtn);
        row.appendChild(delBtn);
        section.appendChild(row);
      }

      archiveList.appendChild(section);
    }
  }

  function previewStyleFor(s) {
    if (s.popBg === 'dark' || s.popBg === 'light') return s.popBg;
    if (s.popBg === 'image' && s.bgUrl && !bgBroken) return 'image';
    return s.systemDark ? 'dark' : 'light';
  }

  function renderStudioPreview(s) {
    if (s.bgUrl !== lastBgUrl) {
      lastBgUrl = s.bgUrl || '';
      bgBroken = false;
      if (lastBgUrl) {
        previewBgImg.src = lastBgUrl;
        thumbImg.src = lastBgUrl;
      } else {
        previewBgImg.removeAttribute('src');
        thumbImg.removeAttribute('src');
      }
    }
    const mode = previewStyleFor(s);
    previewCard.className = `preview-card ${mode}`;
    previewBgImg.hidden = mode !== 'image';
    if (previewCatUrl) {
      previewSprite.style.backgroundImage = `url("${previewCatUrl}")`;
    }
    const hasImg = Boolean(s.bgUrl);
    thumbRow.hidden = !hasImg;
    pickImgRow.hidden = hasImg;
    bgSel.options[3].textContent = hasImg ? 'My own image' : 'My own image…';
  }

  function ensureSwatches(presets) {
    if (swatchesEl.children.length === presets.length) return;
    while (swatchesEl.firstChild) swatchesEl.removeChild(swatchesEl.firstChild);
    for (const c of presets) {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'sw';
      btn.setAttribute('role', 'radio');
      btn.dataset.coat = c.id;
      btn.title = c.name;
      btn.setAttribute('aria-label', c.name);
      swatchesEl.appendChild(btn);
    }
  }

  function ensureCustomCoatButton() {
    if (customCoatBtn || !customRow) return customCoatBtn;
    const existing = customRow.querySelector('[data-coat-custom]');
    if (existing) {
      customCoatBtn = existing;
      return customCoatBtn;
    }
    const info = customRow.querySelector('.custom-info');
    if (!info) return null;
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'btn ghost sm custom-coat-btn';
    btn.dataset.coatCustom = '';
    btn.setAttribute('aria-pressed', 'false');
    btn.textContent = 'Use custom';
    btn.addEventListener('click', () => {
      kat.set('coat', 'custom');
    });
    info.appendChild(btn);
    customCoatBtn = btn;
    return customCoatBtn;
  }

  async function renderCoat(s) {
    if (s.coats) KatCoat.load(s.coats);
    const presets = KatCoat.getPresets();
    const cur = KatCoat.fromState(s);
    const selectedId = s.coat || 'ginger';
    studioCoatName.textContent = cur.name;

    ensureSwatches(presets);
    const useCustomBtn = ensureCustomCoatButton();
    if (useCustomBtn) {
      useCustomBtn.setAttribute('aria-pressed', String(selectedId === 'custom'));
    }

    const anyPresetSelected = presets.some((p) => p.id === selectedId);
    Array.from(swatchesEl.children).forEach((btn, idx) => {
      const isSelected = btn.dataset.coat === selectedId;
      btn.setAttribute('aria-checked', String(isSelected));
      btn.setAttribute('tabindex', isSelected || (!anyPresetSelected && idx === 0) ? '0' : '-1');
      const coatObj = presets.find((c) => c.id === btn.dataset.coat);
      if (coatObj) {
        KatCoat.paint(coatObj, 9)
          .then((thumbUrl) => {
            btn.style.backgroundImage = `url("${thumbUrl}")`;
          })
          .catch(() => {
            // Keep previous swatch image if repaint fails.
          });
      }
    });

    if (document.activeElement !== furIn) furIn.value = '#' + (s.customFur || '9a6a4a');
    if (document.activeElement !== chestIn) chestIn.value = '#' + (s.customChest || 'f6eee4');

    const key = [cur.fur, cur.stripe, cur.chest, cur.outline, cur.eye].join('|');
    if (key !== lastCoatKey) {
      lastCoatKey = key;
      try {
        const [sheetUrl, sleepUrl, sitUrl] = await Promise.all([
          KatCoat.paint(cur),
          KatCoat.paint(cur, 15),
          KatCoat.paint(cur, 9),
        ]);
        idleEl.style.backgroundImage = `url("${sheetUrl}")`;
        emptyCatUrl = sleepUrl;
        previewCatUrl = sitUrl;
        previewSprite.style.backgroundImage = `url("${sitUrl}")`;
        for (const el of document.querySelectorAll('.empty-cat')) {
          el.style.backgroundImage = `url("${sleepUrl}")`;
        }
      } catch (_err) {
        // Keep previous sprite sheet if repaint fails.
      }
    }

    if (key !== lastIconKey) {
      lastIconKey = key;
      try {
        const iconUrl = await KatCoat.renderIconDataUrl(cur, 48);
        if (typeof kat.setAppIcon === 'function') {
          kat.setAppIcon(iconUrl).catch(() => {});
        }
      } catch (_err) {
        // Ignore icon generation errors.
      }
    }
  }

  function renderSettings(s) {
    for (const btn of themeSetBtns) {
      btn.setAttribute('aria-pressed', String(btn.dataset.themeSet === s.theme));
    }
    everySel.value = String(s.every);
    bgSel.value = s.popBg;
    popOnEl.checked = Boolean(s.popOn);
    checkInEl.checked = Boolean(s.dailyCheckIn);
    quietEnabledEl.checked = Boolean(s.quietHours && s.quietHours.enabled);
    quietTimes.hidden = !quietEnabledEl.checked;
    if (s.quietHours) {
      if (document.activeElement !== quietStartEl) quietStartEl.value = s.quietHours.start || '22:00';
      if (document.activeElement !== quietEndEl) quietEndEl.value = s.quietHours.end || '08:00';
    }
    pauseFullscreenEl.checked = Boolean(s.pauseInFullscreen);
    soundEnabledEl.checked = Boolean(s.soundEnabled);
    if (document.activeElement !== hotkeyIn) hotkeyIn.value = s.globalHotkey || '';

    const active = s.hotkeyActive !== false && !s.hotkeyError;
    hotkeyStatus.textContent = active ? 'Active' : 'Conflict';
    hotkeyStatus.classList.toggle('error', !active);
    if (s.hotkeyError) {
      hotkeyErrorEl.hidden = false;
      hotkeyErrorEl.textContent = s.hotkeyError;
    } else {
      hotkeyErrorEl.hidden = true;
      hotkeyErrorEl.textContent = '';
    }

    loginEl.checked = Boolean(s.openAtLogin);
    loginNote.textContent = s.openAtLoginMismatch
      ? 'OS startup setting differs from your saved choice (changed in Task Manager or System Settings).'
      : 'Starts hidden in the taskbar tray';

    if (s.appVersion) {
      appVersionEl.textContent = `v${s.appVersion}`;
    }
  }

  function render(s) {
    if (!s) return;
    st = s;
    if (s.moves && s.moves.idleLoop && Array.isArray(s.moves.idleLoop.frames)) {
      idleFrames = s.moves.idleLoop.frames;
      idleIntervalMs = s.moves.idleLoop.intervalMs || 450;
    }
    if (window.KatSfx) {
      window.KatSfx.setEnabled(Boolean(s.soundEnabled));
    }

    document.documentElement.dataset.theme = resolvedTheme(s);
    updateThemeIcon(s.theme || 'system');

    const openCount = (Array.isArray(s.items) ? s.items : []).filter((t) => !t.done).length;
    countEl.textContent =
      openCount === 0 ? 'All clear' : openCount === 1 ? '1 thing to do' : `${openCount} things to do`;
    openBadge.textContent = String(openCount);
    openBadge.setAttribute('aria-label', `${openCount} open ${openCount === 1 ? 'task' : 'tasks'}`);

    if (s.recoveryWarning) {
      recoveryBanner.hidden = false;
      recoveryText.textContent = s.recoveryWarning;
    } else {
      recoveryBanner.hidden = true;
    }

    updateCountdownDisplay({
      minutesToNext: s.minutesToNext,
      snoozeUntil: s.snoozeUntil,
      inQuietHours: s.inQuietHours,
      popOn: s.popOn,
    });

    renderTaskList(s, true);
    renderArchive(s);
    renderStudioPreview(s);
    renderCoat(s);
    renderSettings(s);
  }

  // ---------- Event wiring ----------
  snoozeBtn.addEventListener('click', (e) => {
    e.stopPropagation();
    const open = snoozeMenu.hidden;
    snoozeMenu.hidden = !open;
    snoozeBtn.setAttribute('aria-expanded', String(open));
  });
  document.addEventListener('click', (e) => {
    if (!snoozeMenu.hidden && !snoozeWrap.contains(e.target)) {
      snoozeMenu.hidden = true;
      snoozeBtn.setAttribute('aria-expanded', 'false');
    }
  });
  snoozeMenu.addEventListener('click', async (e) => {
    const btn = e.target.closest('[data-snooze]');
    if (!btn || btn.disabled) return;
    snoozeMenu.hidden = true;
    snoozeBtn.setAttribute('aria-expanded', 'false');
    await kat.snooze(btn.dataset.snooze);
  });

  themeToggleBtn.addEventListener('click', () => {
    const cur = st ? st.theme || 'system' : 'system';
    const next = THEME_CYCLE[(THEME_CYCLE.indexOf(cur) + 1) % THEME_CYCLE.length];
    kat.set('theme', next);
  });

  recoveryDismiss.addEventListener('click', () => {
    kat.dismissRecoveryWarning();
  });

  // Tab bar + roving tabindex Arrow navigation
  for (const btn of tabButtons) {
    btn.addEventListener('click', () => selectTab(btn.dataset.tab));
    btn.addEventListener('keydown', (e) => {
      const idx = TAB_ORDER.indexOf(btn.dataset.tab);
      let nextIdx = -1;
      if (e.key === 'ArrowRight') nextIdx = (idx + 1) % TAB_ORDER.length;
      else if (e.key === 'ArrowLeft') nextIdx = (idx - 1 + TAB_ORDER.length) % TAB_ORDER.length;
      else if (e.key === 'Home') nextIdx = 0;
      else if (e.key === 'End') nextIdx = TAB_ORDER.length - 1;
      if (nextIdx >= 0) {
        e.preventDefault();
        selectTab(TAB_ORDER[nextIdx], true);
      }
    });
  }

  // Hero quick action + pettable cat
  heroActionBtn.addEventListener('click', () => {
    const act = heroActionBtn.dataset.action;
    if (act === 'snooze-15') kat.snooze('15m');
    else if (act === 'resume-snooze') kat.snooze('resume');
    else if (act === 'resume-pop') kat.set('popOn', true);
    else if (act === 'send-cat') kat.sendCat(false);
  });

  heroCat.addEventListener('click', () => {
    petActiveUntil = Date.now() + 1300;
    petStep = 0;
    if (window.KatSfx) window.KatSfx.play('pet');
    if (!prefersReducedMotion()) {
      const heart = document.createElementNS(SVG_NS, 'svg');
      heart.setAttribute('viewBox', '0 0 24 24');
      heart.setAttribute('fill', 'currentColor');
      heart.setAttribute('class', 'pet-heart');
      heart.setAttribute('aria-hidden', 'true');
      const path = document.createElementNS(SVG_NS, 'path');
      path.setAttribute(
        'd',
        'M12 21s-7-4.35-9.33-8.28C.6 9.2 2.4 5 6.4 5c2.2 0 3.9 1.2 4.9 2.7h1.4C13.7 6.2 15.4 5 17.6 5c4 0 5.8 4.2 3.73 7.72C19 16.65 12 21 12 21z'
      );
      heart.appendChild(path);
      petHearts.appendChild(heart);
      setTimeout(() => heart.remove(), 950);
    }
  });

  // Add form
  addPriority.addEventListener('change', () => {
    addPrioDot.dataset.priority = addPriority.value;
  });
  addDue.addEventListener('change', () => {
    clearDueBtn.hidden = !addDue.value;
  });
  clearDueBtn.addEventListener('click', () => {
    addDue.value = '';
    clearDueBtn.hidden = true;
  });
  addForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    const text = addIn.value.trim();
    if (!text) return;
    const payload = {
      text,
      priority: addPriority.value,
      due: addDue.value || null,
    };
    const res = await kat.add(payload);
    if (res && res.ok) {
      addIn.value = '';
      if (window.KatSfx) window.KatSfx.play('pop');
    } else if (res && res.error) {
      showToast(res.error, false);
    }
  });

  // Filters & search
  for (const btn of filterButtons) {
    btn.addEventListener('click', () => {
      activeFilter = btn.dataset.filter;
      if (st) renderTaskList(st);
    });
  }
  searchToggle.addEventListener('click', () => {
    const show = searchWrap.hidden;
    searchWrap.hidden = !show;
    searchToggle.setAttribute('aria-expanded', String(show));
    if (show) searchIn.focus();
    else {
      searchQuery = '';
      searchIn.value = '';
      if (st) renderTaskList(st);
    }
  });
  searchIn.addEventListener('input', () => {
    searchQuery = searchIn.value.trim();
    if (st) renderTaskList(st);
  });
  searchClear.addEventListener('click', () => {
    searchQuery = '';
    searchIn.value = '';
    if (st) renderTaskList(st);
    searchIn.focus();
  });

  archiveNowBtn.addEventListener('click', async () => {
    const res = await kat.archiveFinished();
    if (res && res.count > 0) showToast(`Archived ${res.count} ${res.count === 1 ? 'task' : 'tasks'}`, true);
  });

  // Archive controls
  archiveSearch.addEventListener('input', () => {
    archiveQuery = archiveSearch.value.trim();
    if (st) renderArchive(st);
  });
  clearArchiveBtn.addEventListener('click', () => {
    clearArchiveBtn.hidden = true;
    clearArchiveConfirm.hidden = false;
    clearArchiveNo.focus();
  });
  clearArchiveNo.addEventListener('click', () => {
    clearArchiveConfirm.hidden = true;
    clearArchiveBtn.hidden = false;
  });
  clearArchiveYes.addEventListener('click', async () => {
    clearArchiveConfirm.hidden = true;
    clearArchiveBtn.hidden = false;
    const res = await kat.clearArchive();
    if (res && res.count > 0) showToast('Archive cleared', true);
  });

  // Studio controls
  swatchesEl.addEventListener('click', (e) => {
    const btn = e.target.closest('[data-coat]');
    if (btn) kat.set('coat', btn.dataset.coat);
  });
  swatchesEl.addEventListener('keydown', (e) => {
    const btns = Array.from(swatchesEl.querySelectorAll('[data-coat]'));
    const idx = btns.indexOf(e.target.closest('[data-coat]'));
    if (idx === -1 || btns.length === 0) return;
    let nextIdx = -1;
    if (e.key === 'ArrowRight' || e.key === 'ArrowDown') nextIdx = (idx + 1) % btns.length;
    else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') nextIdx = (idx - 1 + btns.length) % btns.length;
    else if (e.key === 'Home') nextIdx = 0;
    else if (e.key === 'End') nextIdx = btns.length - 1;
    if (nextIdx >= 0) {
      e.preventDefault();
      const target = btns[nextIdx];
      for (let i = 0; i < btns.length; i++) {
        btns[i].setAttribute('tabindex', i === nextIdx ? '0' : '-1');
      }
      target.focus();
      kat.set('coat', target.dataset.coat);
    }
  });

  function scheduleCustomColor(key, hex) {
    if (colorDebounceTimer) clearTimeout(colorDebounceTimer);
    colorDebounceTimer = setTimeout(async () => {
      if (st && st.coat !== 'custom') {
        await kat.set('coat', 'custom');
      }
      await kat.set(key, hex);
    }, 80);
  }
  furIn.addEventListener('input', () => scheduleCustomColor('customFur', furIn.value.slice(1).toLowerCase()));
  chestIn.addEventListener('input', () => scheduleCustomColor('customChest', chestIn.value.slice(1).toLowerCase()));

  async function handleChooseImage() {
    imgError.hidden = true;
    imgError.textContent = '';
    const res = await kat.chooseImage();
    if (res && !res.ok && !res.canceled && res.error) {
      imgError.hidden = false;
      imgError.textContent = res.error;
      if (st) bgSel.value = st.popBg;
    } else if (res && res.canceled && st) {
      bgSel.value = st.popBg;
    }
  }

  bgSel.addEventListener('change', async () => {
    imgError.hidden = true;
    if (bgSel.value === 'image' && !(st && st.bgUrl)) {
      await handleChooseImage();
    } else {
      await kat.set('popBg', bgSel.value);
    }
  });
  pickImgBtn.addEventListener('click', handleChooseImage);
  changeImgBtn.addEventListener('click', handleChooseImage);
  removeImgBtn.addEventListener('click', async () => {
    imgError.hidden = true;
    await kat.clearImage();
  });
  previewBgImg.addEventListener('error', () => {
    bgBroken = true;
    previewBgImg.hidden = true;
    previewCard.classList.remove('image');
    previewCard.classList.add('dark');
  });

  sendCatBtn.addEventListener('click', () => kat.sendCat(false));
  checkInNowBtn.addEventListener('click', () => kat.sendCat(true));
  soundTestBtn.addEventListener('click', () => {
    if (window.KatSfx) window.KatSfx.play('pet', true);
  });

  // Settings controls
  for (const btn of themeSetBtns) {
    btn.addEventListener('click', () => kat.set('theme', btn.dataset.themeSet));
  }
  everySel.addEventListener('change', () => kat.set('every', Number(everySel.value)));
  popOnEl.addEventListener('change', () => kat.set('popOn', popOnEl.checked));
  checkInEl.addEventListener('change', () => kat.set('dailyCheckIn', checkInEl.checked));
  pauseFullscreenEl.addEventListener('change', () => kat.set('pauseInFullscreen', pauseFullscreenEl.checked));
  soundEnabledEl.addEventListener('change', () => kat.set('soundEnabled', soundEnabledEl.checked));
  loginEl.addEventListener('change', () => kat.set('openAtLogin', loginEl.checked));

  function saveQuietHours() {
    kat.set('quietHours', {
      enabled: quietEnabledEl.checked,
      start: quietStartEl.value || '22:00',
      end: quietEndEl.value || '08:00',
    });
  }
  quietEnabledEl.addEventListener('change', saveQuietHours);
  quietStartEl.addEventListener('change', saveQuietHours);
  quietEndEl.addEventListener('change', saveQuietHours);

  hotkeySaveBtn.addEventListener('click', async () => {
    const val = hotkeyIn.value.trim();
    if (!val) return;
    const res = await kat.set('globalHotkey', val);
    if (res && !res.ok) {
      showToast(res.error || 'Could not save shortcut.', false);
    }
  });
  openQuickAddBtn.addEventListener('click', () => kat.openQuickAdd());

  for (const btn of importModeBtns) {
    btn.addEventListener('click', () => {
      importMode = btn.dataset.importMode;
      for (const b of importModeBtns) {
        b.setAttribute('aria-pressed', String(b.dataset.importMode === importMode));
      }
    });
  }
  exportBtn.addEventListener('click', async () => {
    backupStatus.hidden = true;
    const res = await kat.exportBackup();
    if (res && res.ok) {
      backupStatus.hidden = false;
      backupStatus.textContent = 'Backup exported successfully.';
    } else if (res && !res.canceled && res.error) {
      backupStatus.hidden = false;
      backupStatus.textContent = res.error;
    }
  });
  importBtn.addEventListener('click', async () => {
    backupStatus.hidden = true;
    const res = await kat.importBackup(importMode);
    if (res && res.ok) {
      backupStatus.hidden = false;
      backupStatus.textContent =
        importMode === 'replace'
          ? `Replaced list with ${res.replaced} ${res.replaced === 1 ? 'task' : 'tasks'}.`
          : `Merged ${res.added} new ${res.added === 1 ? 'task' : 'tasks'}.`;
    } else if (res && !res.canceled && res.error) {
      backupStatus.hidden = false;
      backupStatus.textContent = res.error;
    }
  });
  openFolderBtn.addEventListener('click', () => kat.openDataFolder());
  openReleasesBtn.addEventListener('click', () => kat.openReleases());

  // Toast
  toastUndo.addEventListener('click', async () => {
    hideToast();
    await kat.undo();
  });
  toastDismiss.addEventListener('click', hideToast);

  // Global keyboard shortcuts
  document.addEventListener('keydown', (e) => {
    const tag = document.activeElement ? document.activeElement.tagName : '';
    const typing = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT';

    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'n') {
      e.preventDefault();
      selectTab('tasks');
      addIn.focus();
      return;
    }
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'f') {
      e.preventDefault();
      if (activeTab === 'archive') {
        archiveSearch.focus();
      } else {
        selectTab('tasks');
        searchWrap.hidden = false;
        searchToggle.setAttribute('aria-expanded', 'true');
        searchIn.focus();
      }
      return;
    }
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z' && !e.shiftKey && !typing) {
      e.preventDefault();
      kat.undo();
      return;
    }
    if (e.key === 'Escape') {
      if (!snoozeMenu.hidden) {
        snoozeMenu.hidden = true;
        snoozeBtn.setAttribute('aria-expanded', 'false');
        snoozeBtn.focus();
      } else if (!clearArchiveConfirm.hidden) {
        clearArchiveConfirm.hidden = true;
        clearArchiveBtn.hidden = false;
      } else if (!searchWrap.hidden && !searchIn.value) {
        searchWrap.hidden = true;
        searchToggle.setAttribute('aria-expanded', 'false');
      }
      return;
    }
    if (!typing && !e.metaKey && !e.ctrlKey && !e.altKey) {
      const idx = ['1', '2', '3', '4'].indexOf(e.key);
      if (idx >= 0) {
        e.preventDefault();
        selectTab(TAB_ORDER[idx]);
      }
    }
  });

  // Idle sprite loop
  function paintIdleFrame() {
    const frameW = idleEl.clientWidth || 120;
    let frame = idleFrames[idleIdx] ?? 9;
    if (Date.now() < petActiveUntil) {
      frame = petFrames[petStep % petFrames.length];
      petStep++;
    } else {
      idleIdx = (idleIdx + 1) % idleFrames.length;
    }
    idleEl.style.backgroundPosition = `${-frame * frameW}px 0`;
  }
  paintIdleFrame();
  setInterval(() => {
    if (!prefersReducedMotion() || Date.now() < petActiveUntil) {
      paintIdleFrame();
    }
  }, idleIntervalMs);

  // IPC subscriptions
  kat.onState(render);
  if (typeof kat.onCountdown === 'function') {
    kat.onCountdown(updateCountdownDisplay);
  }
  if (typeof kat.onToast === 'function') {
    kat.onToast((info) => {
      if (info && info.message) showToast(info.message, Boolean(info.undoable));
    });
  }
  kat
    .getState()
    .then(render)
    .catch(() => {});
})();
