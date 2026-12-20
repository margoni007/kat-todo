'use strict';

const { contextBridge, ipcRenderer } = require('electron');

function subscribe(channel, fn) {
  if (typeof fn !== 'function') return () => {};
  const handler = (_e, payload) => fn(payload);
  ipcRenderer.on(channel, handler);
  return () => ipcRenderer.removeListener(channel, handler);
}

contextBridge.exposeInMainWorld('kat', {
  getCatState: () => ipcRenderer.invoke('get-cat-state'),
  onCatFrame: (fn) => subscribe('cat-frame', fn),
  onCoatUpdate: (fn) => subscribe('coat-update', fn),
  catCaught: () => ipcRenderer.send('cat-caught'),
  catPet: () => ipcRenderer.send('cat-pet'),
});
