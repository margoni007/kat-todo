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
  add: (payload) => ipcRenderer.invoke('add', payload),
  toggle: (id) => ipcRenderer.invoke('toggle', id),
  snooze: (preset) => ipcRenderer.invoke('snooze', preset),
  markCheckedIn: () => ipcRenderer.invoke('mark-checked-in'),
  cardFocus: () => ipcRenderer.send('card-focus'),
  cardSize: (h) => ipcRenderer.send('card-size', h),
  cardClose: () => ipcRenderer.send('card-close'),
  cardOpen: () => ipcRenderer.send('card-open'),
});
