(() => {
  'use strict'
  const lock = (target, key) => {
    const descriptor = Object.getOwnPropertyDescriptor(target, key)
    if (!descriptor || descriptor.configurable) {
      Object.defineProperty(target, key, { value: undefined, writable: false, configurable: false })
    }
  }
  for (const key of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'WebTransport', 'WebSocket', 'Worker', 'SharedWorker', 'BroadcastChannel']) {
    lock(window, key)
  }
  // A new child window has its own JavaScript globals, even when it has no URL.
  for (const node of [HTMLIFrameElement, HTMLFrameElement, HTMLObjectElement, HTMLEmbedElement]) {
    for (const key of ['contentWindow', 'contentDocument', 'getSVGDocument']) lock(node.prototype, key)
  }
  Object.defineProperty(HTMLIFrameElement.prototype, 'srcdoc', {
    configurable: false, get() { return '' }, set() { return undefined }
  })
  for (const key of ['mediaDevices', 'geolocation', 'serviceWorker', 'usb', 'bluetooth', 'clipboard', 'credentials']) {
    lock(Navigator.prototype, key)
  }
})()
