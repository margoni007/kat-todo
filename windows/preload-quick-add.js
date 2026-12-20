'use strict';

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('kat', {
  add: (payload) => ipcRenderer.invoke('add', payload),
  close: () => ipcRenderer.send('quick-add-close'),
  getTheme: () => ipcRenderer.invoke('get-theme'),
});
