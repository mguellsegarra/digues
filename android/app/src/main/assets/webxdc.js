// Digues supplies identity and the origin-scoped message channel before this file runs.
((profile) => {
  'use strict'
  if (Object.prototype.hasOwnProperty.call(window, 'webxdc')) return
  const send = (method, body) => window.DiguesNative.postMessage(JSON.stringify({ method, body }))
  const load = async serial => {
    const response = await fetch('/webxdc-update.json?' + serial, { cache: 'no-store' })
    if (!response.ok) throw new Error('Status updates unavailable')
    return response.json()
  }
  let listener
  let cursor = 0
  let generation = 0
  let running
  let dirty = false
  const refresh = () => {
    dirty = true
    if (!running) running = (async () => {
      try {
        while (dirty && listener) {
          dirty = false
          const version = generation
          const updates = await load(cursor)
          for (const update of updates) {
            if (version !== generation) break
            if (update.serial <= cursor) continue
            listener(update)
            // A callback can synchronously replace itself and reset the cursor.
            if (version !== generation) break
            cursor = Math.max(cursor, Number(update.serial) || 0)
          }
        }
      } finally {
        running = null
      }
    })()
    return running
  }
  Object.defineProperty(window, '__webxdcUpdate', { value: () => {
    if (listener) refresh().catch(() => send('loadFailed', null))
  } })
  const encode = blob => new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onerror = () => reject(reader.error)
    reader.onload = () => resolve(reader.result.slice(reader.result.indexOf(',') + 1))
    reader.readAsDataURL(blob)
  })
  let realtime
  Object.defineProperty(window, '__webxdcRealtime', { value: bytes => {
    if (realtime && realtime.callback) realtime.callback(new Uint8Array(bytes))
  } })
  const api = {
    ...profile,
    setUpdateListener(cb, serial = 0) {
      if (typeof cb !== 'function' || !Number.isSafeInteger(serial) || serial < 0 || serial > 0xffffffff) throw new TypeError('Invalid listener')
      generation++
      listener = cb
      cursor = serial
      return refresh()
    },
    getAllUpdates() { return load(0) },
    sendUpdate(update) {
      if (!update || !('payload' in update)) throw new TypeError('Missing payload')
      if (new TextEncoder().encode(JSON.stringify(update)).length > profile.sendUpdateMaxSize)
        throw new RangeError('Update too large')
      send('update', update)
    },
    async sendToChat(message) {
      if (!message || (!message.file && !message.text)) throw new TypeError('Missing text or file')
      const body = {}
      if (message.text) body.text = String(message.text)
      if (message.file) {
        const file = message.file
        if (!file.name) throw new TypeError('Missing filename')
        const formats = ['blob', 'base64', 'plainText'].filter(k => k in file)
        if (formats.length !== 1) throw new TypeError('Choose one file format')
        body.name = String(file.name)
        if (file.blob && file.blob.size > 64 * 1024 * 1024) throw new RangeError('File too large')
        if ('blob' in file) body.base64 = await encode(file.blob)
        else if ('plainText' in file) body.base64 = await encode(new Blob([file.plainText]))
        else body.base64 = file.base64
      }
      if (body.base64 && body.base64.length > 88 * 1024 * 1024) throw new RangeError('File too large')
      send('share', body)
    },
    importFiles(filters = {}) {
      return new Promise(resolve => {
        const input = document.createElement('input')
        input.type = 'file'
        input.accept = [...(filters.extensions || []), ...(filters.mimeTypes || [])].join(',')
        input.multiple = !!filters.multiple
        input.hidden = true
        const done = () => {
          const files = Array.from(input.files || [])
          input.remove()
          resolve(files)
        }
        input.onchange = done
        input.oncancel = done
        document.body.appendChild(input)
        input.click()
      })
    },
    joinRealtimeChannel() {
      if (realtime) return realtime
      const channel = {
        setListener(listener) { this.callback = listener },
        send(data) {
          if (!(data instanceof Uint8Array) || data.byteLength > 128000) throw new TypeError('Invalid realtime data')
          if (realtime === this) send('realtime', Array.from(data))
        },
        leave() {
          if (realtime === this) {
            realtime = null
            send('leave', null)
          }
        }
      }
      realtime = channel
      send('join', null)
      return channel
    }
  }
  Object.defineProperty(window, 'webxdc', { value: Object.freeze(api) })
})(__DIGUES_PROFILE__)
