'use strict';

const { contextBridge, ipcRenderer } = require('electron');

function subscribe(channel, fn) {
  if (typeof fn !== 'function') return () => {};
  const handler = (_e, payload) => fn(payload);
  ipcRenderer.on(channel, handler);
  return () => ipcRenderer.removeListener(channel, handler);
}

contextBridge.exposeInMainWorld('kat', {
  getState: () => ipcRenderer.invoke('get-state'),
  onState: (fn) => subscribe('state', fn),
  onCountdown: (fn) => subscribe('countdown', fn),
  onToast: (fn) => subscribe('toast', fn),
  add: (payload) => ipcRenderer.invoke('add', payload),
  update: (id, patch) => ipcRenderer.invoke('update', id, patch),
  toggle: (id) => ipcRenderer.invoke('toggle', id),
  remove: (id) => ipcRenderer.invoke('remove', id),
  reorder: (orderedIds) => ipcRenderer.invoke('reorder', orderedIds),
  archiveFinished: () => ipcRenderer.invoke('archive-finished'),
  restoreArchived: (id) => ipcRenderer.invoke('restore-archived', id),
  deleteArchived: (id) => ipcRenderer.invoke('delete-archived', id),
  clearArchive: () => ipcRenderer.invoke('clear-archive'),
  undo: () => ipcRenderer.invoke('undo'),
  set: (key, val) => ipcRenderer.invoke('set', key, val),
  snooze: (preset) => ipcRenderer.invoke('snooze', preset),
  chooseImage: () => ipcRenderer.invoke('choose-image'),
  clearImage: () => ipcRenderer.invoke('clear-image'),
  sendCat: (checkIn) => ipcRenderer.invoke('send-cat', Boolean(checkIn)),
  openQuickAdd: () => ipcRenderer.invoke('open-quick-add'),
  exportBackup: () => ipcRenderer.invoke('export-backup'),
  importBackup: (mode) => ipcRenderer.invoke('import-backup', mode),
  openDataFolder: () => ipcRenderer.invoke('open-data-folder'),
  openReleases: () => ipcRenderer.invoke('open-releases'),
  setAppIcon: (dataUrl) => ipcRenderer.invoke('set-app-icon', dataUrl),
  dismissRecoveryWarning: () => ipcRenderer.invoke('dismiss-recovery-warning'),
});
