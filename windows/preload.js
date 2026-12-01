const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('kat', {
  getState: () => ipcRenderer.invoke('get-state'),
  onState: fn => ipcRenderer.on('state', (e, s) => fn(s)),
  onCatFrame: fn => ipcRenderer.on('cat-frame', (e, f) => fn(f)),
  add: text => ipcRenderer.send('add', text),
  toggle: id => ipcRenderer.send('toggle', id),
  remove: id => ipcRenderer.send('remove', id),
  clearFinished: () => ipcRenderer.send('clear-finished'),
  set: (key, val) => ipcRenderer.send('set', key, val),
  chooseImage: () => ipcRenderer.invoke('choose-image'),
  sendCat: checkIn => ipcRenderer.send('send-cat', checkIn),
  catCaught: () => ipcRenderer.send('cat-caught'),
  cardSize: h => ipcRenderer.send('card-size', h),
  cardClose: () => ipcRenderer.send('card-close'),
  cardOpen: () => ipcRenderer.send('card-open')
});
