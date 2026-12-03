import Foundation

/// The `window.webxdc` object an app finds when it loads `webxdc.js`, per the webxdc API spec.
enum WebxdcBridge {
    /// Handlers the page posts to through `webkit.messageHandlers`.
    enum Handler: String, CaseIterable {
        case sendStatusUpdate, sendToChat
    }

    /// Injected before the app's own scripts, in every frame: WebRTC is the one network path the content rules can't
    /// block. The constructors are locked, and a frame the page creates gets the same lock before the page can reach it.
    // shortcut: no public WKWebView switch turns WebRTC off; upgrade if WebKit adds one.
    static let hardening = """
        (() => {
          const lock = (w) => {
            for (const name of ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel"]) {
              try { Object.defineProperty(w, name, { value: undefined, writable: false, configurable: false }); } catch (e) {}
            }
          };
          lock(window);
          for (const name of ["contentWindow", "contentDocument"]) {
            const get = Object.getOwnPropertyDescriptor(HTMLIFrameElement.prototype, name).get;
            Object.defineProperty(HTMLIFrameElement.prototype, name, {
              get() {
                const frame = get.call(this);
                try { lock(name === "contentWindow" ? frame : frame.defaultView); } catch (e) {}
                return frame;
              },
            });
          }
        })();
        """

    /// Strings go through JSON so quotes or newlines in a name can't break out of the script.
    static func script(info: WebxdcInfo, selfName: String) -> String {
        let values: [String: Any] = [
            "selfAddr": info.selfAddr, "selfName": selfName, "sendUpdateInterval": info.sendUpdateInterval,
            "sendUpdateMaxSize": info.sendUpdateMaxSize, "isAppSender": info.isAppSender, "isBroadcast": info.isBroadcast,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: values)) ?? Data("{}".utf8)
        return "const __self = \(String(decoding: data, as: UTF8.self));\n" + body
    }

    // shortcut: no joinRealtimeChannel, the Swift client doesn't deliver the realtime events yet; apps feature-detect it.
    private static let body = """
        window.webxdc = (() => {
          let listener = () => {};
          let lastSerial = 0, running = false, again = false;

          window.__webxdcUpdate = async () => {
            if (running) { again = true; return; }
            running = true;
            try {
              do {
                again = false;
                const updates = await fetch("webxdc-update.json?" + lastSerial).then((r) => r.json());
                for (const update of updates) {
                  listener(update);
                  if (lastSerial < update.max_serial) lastSerial = update.max_serial;
                }
              } while (again);
            } catch (e) {
              console.error("webxdc update failed: " + e.message);
            } finally {
              running = false;
            }
          };

          const toBase64 = (blob) => new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => resolve(reader.result.slice(reader.result.indexOf(";base64,") + 8));
            reader.onerror = () => reject(reader.error);
            reader.readAsDataURL(blob);
          });

          return {
            ...__self,
            setUpdateListener: (cb) => { listener = cb; return window.__webxdcUpdate(); },
            getAllUpdates: () => Promise.resolve([]),
            sendUpdate: (update) => {
              webkit.messageHandlers.sendStatusUpdate.postMessage(JSON.stringify(update));
            },
            sendToChat: async (message) => {
              if (!message.file && !message.text) throw new Error("sendToChat() error: file or text missing");
              const data = {};
              if (message.text) data.text = message.text;
              if (message.file) {
                const file = message.file;
                if (!file.name) throw new Error("sendToChat() error: file name missing");
                const kinds = ["blob", "base64", "plainText"].filter((k) => k in file);
                if (kinds.length !== 1) throw new Error("sendToChat() error: exactly one of blob, base64 or plainText");
                data.name = file.name;
                data.base64 = kinds[0] === "blob" ? await toBase64(file.blob)
                  : kinds[0] === "plainText" ? await toBase64(new Blob([file.plainText])) : file.base64;
              }
              webkit.messageHandlers.sendToChat.postMessage(JSON.stringify(data));
            },
            importFiles: (filters = {}) => new Promise((resolve) => {
              const input = document.createElement("input");
              input.type = "file";
              input.accept = [...(filters.extensions || []), ...(filters.mimeTypes || [])].join(",");
              input.multiple = filters.multiple || false;
              input.style.display = "none";
              input.onchange = () => { input.remove(); resolve(Array.from(input.files || [])); };
              document.body.appendChild(input);
              input.click();
            }),
          };
        })();
        """
}
