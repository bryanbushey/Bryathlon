// The only bridge between the screens and Windows.
const { contextBridge, ipcRenderer } = require('electron');
const call = name => (...args) => ipcRenderer.invoke('call', name, ...args);
const on = channel => f => { ipcRenderer.on(channel, (_, v) => f(v)); };
contextBridge.exposeInMainWorld('native', {
  boot: ipcRenderer.sendSync('boot'),
  saveSettings: s => ipcRenderer.send('settings', s), log: (name, line) => ipcRenderer.send('log', name, line),
  requestDevice: r => ipcRenderer.send('bt-request', r), chooseDevice: id => ipcRenderer.send('bt-choose', id), onDevices: on('bt-devices'),
  onStrava: on('strava'), onAskQuit: on('ask-quit'),
  ...Object.fromEntries(['listWorkouts', 'saveWorkout', 'trashWorkout', 'openWorkout', 'reveal', 'saveRide', 'nameRide', 'dropRide', 'takeUnfinished', 'latestRide', 'openMain', 'riding', 'fullScreen', 'quit', 'copy', 'strava'].map(n => [n, call(n)])),
});
