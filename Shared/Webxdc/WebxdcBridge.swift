import Foundation

/// The `window.webxdc` object an app finds when it loads `webxdc.js`, per the webxdc API spec.
enum WebxdcBridge {
    /// Handlers the page posts to through `webkit.messageHandlers`.
    enum Handler: String, CaseIterable {
        case sendStatusUpdate, sendToChat
    }

    /// Injected before the app's own scripts, in every frame: WebRTC is the one network path the content rules can't
    /// block. WebKit injects no user script into a new frame's first empty document, and `window[0]` reaches that
    /// document without any getter, so every child frame is locked as soon as the page could reach it: after each DOM
    /// call that can insert one, on every getter that returns one, and (for frames in the parsed HTML) before the next
    /// script runs. A locked frame gets the same hooks, so frames inside frames are covered too.
    // shortcut: no public WKWebView switch turns WebRTC off; upgrade if WebKit adds one.
    static let hardening = """
        (() => {
          const locked = new WeakSet();
          const sweep = () => {
            const visit = (w) => {
              for (let i = 0; i < w.length; i++) {
                try { harden(w[i]); visit(w[i]); } catch (e) {}
              }
            };
            visit(window);
          };
          const after = (proto, name) => {
            const original = proto && Object.getOwnPropertyDescriptor(proto, name);
            if (!original || typeof original.value !== "function") return;
            Object.defineProperty(proto, name, {
              value: function (...args) { try { return original.value.apply(this, args); } finally { sweep(); } },
              writable: false, configurable: false,
            });
          };
          const accessor = (proto, name) => {
            const original = proto && Object.getOwnPropertyDescriptor(proto, name);
            if (!original || !original.get) return;
            Object.defineProperty(proto, name, {
              get() { sweep(); return original.get.call(this); },
              set: original.set && function (value) { try { original.set.call(this, value); } finally { sweep(); } },
              configurable: false,
            });
          };
          const harden = (w) => {
            if (!w || locked.has(w)) return;
            for (const name of ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel"]) {
              try { Object.defineProperty(w, name, { value: undefined, writable: false, configurable: false }); } catch (e) {}
            }
            // Location and capture devices have no WebKit switch either; the page never sees them.
            for (const name of ["geolocation", "mediaDevices"]) {
              try { Object.defineProperty(w.Navigator.prototype, name, { get: () => undefined, configurable: false }); } catch (e) {}
            }
            // Counted as locked only once the constructors are gone, so a failed frame is retried on every sweep.
            if (w.RTCPeerConnection !== undefined || w.webkitRTCPeerConnection !== undefined) return;
            locked.add(w);
            const methods = {
              Node: ["appendChild", "insertBefore", "replaceChild"],
              Element: ["append", "prepend", "after", "before", "replaceWith", "replaceChildren", "insertAdjacentElement",
                        "insertAdjacentHTML", "setHTMLUnsafe"],
              CharacterData: ["after", "before", "replaceWith"],
              DocumentType: ["after", "before", "replaceWith"],
              DocumentFragment: ["append", "prepend", "replaceChildren"],
              ShadowRoot: ["setHTMLUnsafe"],
              Document: ["append", "prepend", "replaceChildren", "write", "writeln", "execCommand"],
              Range: ["insertNode", "surroundContents"],
              HTMLEmbedElement: ["getSVGDocument"],
              HTMLObjectElement: ["getSVGDocument"],
              HTMLIFrameElement: ["getSVGDocument"],
              HTMLFrameElement: ["getSVGDocument"],
            };
            const accessors = {
              Element: ["innerHTML", "outerHTML"],
              ShadowRoot: ["innerHTML"],
              Document: ["body"],
              HTMLIFrameElement: ["contentWindow", "contentDocument"],
              HTMLFrameElement: ["contentWindow", "contentDocument"],
              HTMLObjectElement: ["contentWindow", "contentDocument"],
            };
            for (const [type, names] of Object.entries(methods)) for (const name of names) after(w[type]?.prototype, name);
            for (const [type, names] of Object.entries(accessors)) for (const name of names) accessor(w[type]?.prototype, name);
            // Frames in the parsed HTML: the parser runs pending observers before it runs the next script.
            try { new w.MutationObserver(sweep).observe(w.document, { childList: true, subtree: true }); } catch (e) {}
          };
          harden(window);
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
