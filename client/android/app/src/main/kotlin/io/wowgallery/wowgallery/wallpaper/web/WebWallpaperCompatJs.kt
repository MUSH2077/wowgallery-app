/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.wallpaper.web
internal object WebWallpaperCompatJs {
    val source = """
        window.wallpaperGetUtilities = () => Object.freeze({
          isScreensaver: () => false, isWallpaper: () => true
        });
        (() => {
          let mute = true, isPaused = true, internalPause = false, internalSuspend = false;
          const preferences = new WeakMap(), trackedMedia = new WeakSet();
          const media = new Set(), activeMedia = new Set(), pausedMediaFallback = new Set();
          const pausedMedia = new WeakSet(), pausedAudioContexts = new WeakSet(), resumingAudioContexts = new WeakSet();
          const audioContexts = new Set(), trackedContexts = new WeakSet();
          const audioContextTypes = [window.AudioContext, window.webkitAudioContext]
            .filter((ctor, idx, list) => typeof ctor === 'function' && list.indexOf(ctor) === idx);
          const offlineAudioContextTypes = [window.OfflineAudioContext, window.webkitOfflineAudioContext]
            .filter((ctor, idx, list) => typeof ctor === 'function' && list.indexOf(ctor) === idx);
          const edges = new WeakMap(), gateRefs = new WeakMap(), gates = new Set();
          const supportsWeakRef = typeof WeakRef === 'function';
          const element = window.HTMLMediaElement?.prototype;
          const descriptor = element && Object.getOwnPropertyDescriptor(element, 'muted');
          let registrationsSinceSweep = 0;
          function forEachLive(items, callback) {
            for (const reference of items) {
              const value = supportsWeakRef ? reference.deref() : reference;
              if (value) callback(value, reference);
              else items.delete(reference);
            }
          }
          function track(items, value) {
            const reference = supportsWeakRef ? new WeakRef(value) : value;
            items.add(reference);
            if (++registrationsSinceSweep >= 64) {
              registrationsSinceSweep = 0;
              forEachLive(media, () => {});
              forEachLive(gates, () => {});
              forEachLive(audioContexts, () => {});
            }
            return reference;
          }
          function recordPausedMedia(item) {
            pausedMedia.add(item);
            if (!supportsWeakRef) pausedMediaFallback.add(item);
          }
          function isRealtimeAudioContext(ctx) {
            if (!ctx || typeof ctx.suspend !== 'function') return false;
            if (offlineAudioContextTypes.some(ctor => ctx instanceof ctor)) return false;
            return audioContextTypes.some(ctor => ctx instanceof ctor);
          }
          function trackContext(ctx) {
            if (!isRealtimeAudioContext(ctx) || trackedContexts.has(ctx)) return;
            trackedContexts.add(ctx);
            track(audioContexts, ctx);
            ctx.addEventListener?.('statechange', () => {
              if (isPaused && ctx.state === 'running') {
                pausedAudioContexts.add(ctx);
                internalSuspend = true;
                try { Promise.resolve(ctx.suspend()).catch(() => {}); } catch (_) {}
                finally { internalSuspend = false; }
              }
            });
          }
          function trackMedia(value) {
            if (!trackedMedia.has(value)) {
              trackedMedia.add(value);
              if (supportsWeakRef) track(media, value);
              else if (isMediaElement(value) && value.addEventListener) {
                const remove = () => {
                  if (value.paused || value.ended) activeMedia.delete(value);
                };
                value.addEventListener('pause', remove);
                value.addEventListener('ended', remove);
              }
            }
          }
          function isMediaElement(value) {
            const mediaType = window.HTMLMediaElement;
            return typeof mediaType === 'function' && value instanceof mediaType;
          }
          function trackActiveMedia(value) {
            if (supportsWeakRef || !isMediaElement(value) || !value?.addEventListener) return;
            trackMedia(value);
            activeMedia.add(value);
          }
          function removeGate(value) {
            const reference = gateRefs.get(value);
            if (reference) gates.delete(reference);
            gateRefs.delete(value);
          }
          const setMuted = value => {
            mute = !!value;
            if (descriptor?.set) forEachLive(media, item =>
              descriptor.set.call(item, mute || preferences.get(item) === true));
            forEachLive(activeMedia, item =>
              descriptor?.set?.call(item, mute || preferences.get(item) === true));
            document.querySelectorAll?.('audio,video').forEach(item => {
              addMedia(item);
              descriptor?.set?.call(item, mute || preferences.get(item) === true);
            });
            forEachLive(gates, gate => { gate.gain.value = mute ? 0 : 1; });
          };
          function addMedia(value) {
            if (!isMediaElement(value) || !descriptor?.get || !descriptor?.set) return;
            if (trackedMedia.has(value)) {
              descriptor.set.call(value, mute || preferences.get(value) === true);
              return;
            }
            preferences.set(value, descriptor.get.call(value));
            trackMedia(value);
            descriptor.set.call(value, mute || preferences.get(value) === true);
          }
          if (descriptor?.get && descriptor?.set && descriptor.configurable) {
            Object.defineProperty(element, 'muted', {
              configurable: true, enumerable: descriptor.enumerable,
              get() { return mute || descriptor.get.call(this); },
              set(value) {
                preferences.set(this, !!value);
                trackMedia(this);
                descriptor.set.call(this, mute || !!value);
              }
            });
            const play = element.play;
            const pause = element.pause;
            if (typeof play === 'function') {
              element.play = function(...args) {
                addMedia(this);
                if (isPaused) {
                  recordPausedMedia(this);
                  return Promise.resolve();
                }
                trackActiveMedia(this);
                const result = play.apply(this, args);
                if (!supportsWeakRef) Promise.resolve(result).catch(() => {
                  if (this.paused || this.ended) activeMedia.delete(this);
                });
                return result;
              };
            }
            if (typeof pause === 'function') {
              element.pause = function(...args) {
                if (!internalPause) {
                  pausedMedia.delete(this);
                  pausedMediaFallback.delete(this);
                }
                return pause.apply(this, args);
              };
            }
            document.addEventListener?.('play', event => {
              if (!isMediaElement(event.target)) return;
              addMedia(event.target);
              if (isPaused) {
                recordPausedMedia(event.target);
                internalPause = true;
                try { event.target.pause(); } catch (_) {}
                finally { internalPause = false; }
                return;
              }
              trackActiveMedia(event.target);
            }, true);
          }
          const node = window.AudioNode?.prototype, connect = node?.connect, disconnect = node?.disconnect;
          if (node && typeof connect === 'function' && typeof disconnect === 'function' &&
              audioContextTypes.some(ctor => typeof ctor.prototype?.createGain === 'function')) {
            node.connect = function(destination, output, input) {
              trackContext(this.context);
              if (!isRealtimeAudioContext(this.context)) return connect.apply(this, arguments);
              if (isPaused && this.context.state === 'running') {
                pausedAudioContexts.add(this.context);
                internalSuspend = true;
                try { Promise.resolve(this.context.suspend()).catch(() => {}); } catch (_) {}
                finally { internalSuspend = false; }
              }
              if (destination !== this.context?.destination) return connect.apply(this, arguments);
              const sourceOutput = output === undefined ? 0 : output;
              const targetInput = input === undefined ? 0 : input;
              let routes = edges.get(this);
              if (routes?.some(route => route.destination === destination &&
                  route.sourceOutput === sourceOutput && route.targetInput === targetInput)) {
                return destination;
              }
              const gate = this.context.createGain();
              gate.gain.value = mute ? 0 : 1;
              gateRefs.set(gate, track(gates, gate));
              let sourceConnected = false;
              try {
                connect.call(this, gate, sourceOutput, 0);
                sourceConnected = true;
                connect.call(gate, destination, 0, targetInput);
              } catch (error) {
                if (sourceConnected) disconnect.call(this, gate);
                disconnect.call(gate);
                removeGate(gate);
                throw error;
              }
              if (!routes) { routes = []; edges.set(this, routes); }
              routes.push({destination, gate, sourceOutput, targetInput});
              if (!supportsWeakRef && typeof this.start === 'function' && this.addEventListener) {
                this.addEventListener('ended', () => this.disconnect(), {once: true});
              }
              return destination;
            };
            node.disconnect = function(destination, output, input) {
              const routes = edges.get(this);
              if (arguments.length === 0) {
                const result = disconnect.apply(this, arguments);
                routes?.forEach(({gate}) => { disconnect.call(gate); removeGate(gate); });
                edges.delete(this);
                return result;
              }
              if (typeof destination === 'number') {
                const result = disconnect.apply(this, arguments);
                routes?.filter(route => route.sourceOutput === destination).forEach(route => {
                  disconnect.call(route.gate);
                  removeGate(route.gate);
                  routes.splice(routes.indexOf(route), 1);
                });
                if (routes?.length === 0) edges.delete(this);
                return result;
              }
              const sourceOutput = output === undefined ? 0 : output;
              const targetInput = input === undefined ? 0 : input;
              const matches = routes?.filter(route => route.destination === destination &&
                (arguments.length < 2 || route.sourceOutput === sourceOutput) &&
                (arguments.length < 3 || route.targetInput === targetInput)) ?? [];
              if (matches.length === 0) return disconnect.apply(this, arguments);
              matches.forEach(route => {
                disconnect.call(this, route.gate);
                disconnect.call(route.gate);
                removeGate(route.gate);
                routes.splice(routes.indexOf(route), 1);
              });
              if (routes.length === 0) edges.delete(this);
            };
          }
          audioContextTypes.forEach(ctor => {
            const proto = ctor.prototype;
            if (!proto) return;
            const resumeContext = proto.resume;
            if (typeof resumeContext === 'function') {
              proto.resume = function(...args) {
                trackContext(this);
                if (isPaused && isRealtimeAudioContext(this)) {
                  pausedAudioContexts.add(this);
                  return Promise.resolve();
                }
                if (isRealtimeAudioContext(this)) resumingAudioContexts.add(this);
                const result = resumeContext.apply(this, args);
                if (isRealtimeAudioContext(this)) {
                  Promise.resolve(result).then(
                    () => resumingAudioContexts.delete(this),
                    () => resumingAudioContexts.delete(this),
                  );
                }
                return result;
              };
            }
            const suspendContext = proto.suspend;
            if (typeof suspendContext === 'function') {
              proto.suspend = function(...args) {
                trackContext(this);
                resumingAudioContexts.delete(this);
                if (!internalSuspend) pausedAudioContexts.delete(this);
                return suspendContext.apply(this, args);
              };
            }
            const closeContext = proto.close;
            if (typeof closeContext === 'function') {
              proto.close = function(...args) {
                pausedAudioContexts.delete(this);
                resumingAudioContexts.delete(this);
                const result = closeContext.apply(this, args);
                forEachLive(audioContexts, (ctx, reference) => {
                  if (ctx === this) audioContexts.delete(reference);
                });
                if (!supportsWeakRef) {
                  forEachLive(gates, (gate, reference) => {
                    if (gate.context === this) {
                      gates.delete(reference);
                      gateRefs.delete(gate);
                    }
                  });
                }
                return result;
              };
            }
          });
          if (typeof Proxy === 'function') {
            const proxied = new Map();
            ['AudioContext', 'webkitAudioContext'].forEach(name => {
              const original = window[name];
              if (typeof original !== 'function') return;
              let wrapped = proxied.get(original);
              if (!wrapped) {
                wrapped = new Proxy(original, {
                  construct(target, args, newTarget) {
                    const ctx = Reflect.construct(target, args, newTarget === wrapped ? target : newTarget);
                    trackContext(ctx);
                    if (isPaused && isRealtimeAudioContext(ctx) && ctx.state === 'running') {
                      pausedAudioContexts.add(ctx);
                      internalSuspend = true;
                      try { Promise.resolve(ctx.suspend()).catch(() => {}); } catch (_) {}
                      finally { internalSuspend = false; }
                    }
                    return ctx;
                  }
                });
                proxied.set(original, wrapped);
              }
              try { window[name] = wrapped; } catch (_) {}
            });
          }
          const setPaused = value => {
            isPaused = !!value;
            const visited = new Set();
            const handleMedia = item => {
              if (!item || visited.has(item)) return;
              visited.add(item);
              if (isPaused) {
                if (!item.paused && !item.ended) {
                  recordPausedMedia(item);
                  internalPause = true;
                  try { item.pause(); } catch (_) {}
                  finally { internalPause = false; }
                }
              } else if (pausedMedia.has(item)) {
                pausedMedia.delete(item);
                pausedMediaFallback.delete(item);
                if (!item.ended) {
                  try { Promise.resolve(item.play?.()).catch(() => {}); } catch (_) {}
                }
              }
            };
            forEachLive(media, handleMedia);
            forEachLive(activeMedia, handleMedia);
            if (!isPaused && pausedMediaFallback.size) {
              [...pausedMediaFallback].forEach(handleMedia);
              pausedMediaFallback.clear();
            }
            document.querySelectorAll?.('audio,video').forEach(item => {
              addMedia(item);
              handleMedia(item);
            });
            forEachLive(audioContexts, ctx => {
              if (isPaused) {
                if (ctx.state === 'running' || resumingAudioContexts.has(ctx)) {
                  pausedAudioContexts.add(ctx);
                  internalSuspend = true;
                  try { Promise.resolve(ctx.suspend()).catch(() => {}); } catch (_) {}
                  finally { internalSuspend = false; }
                }
              } else if (pausedAudioContexts.has(ctx)) {
                pausedAudioContexts.delete(ctx);
                if (ctx.state !== 'closed') {
                  try { Promise.resolve(ctx.resume()).catch(() => {}); } catch (_) {}
                }
              }
            });
          };
          window.__wallforgeSetMuted = setMuted;
          window.__wallforgeSetPaused = setPaused;
        })();
        for (const name of ['localStorage', 'sessionStorage']) {
          // Native DOM storage stays disabled; every document owns two independent memory maps.
          const values = new Map();
          const storage = {
            getItem(key) { return values.get(String(key)) ?? null; },
            setItem(key, value) { values.set(String(key), String(value)); },
            removeItem(key) { values.delete(String(key)); },
            clear() { values.clear(); },
            key(index) { return [...values.keys()][Number(index) >>> 0] ?? null; }
          };
          Object.defineProperty(storage, 'length', {get: () => values.size});
          try { Object.defineProperty(window, name, {configurable: true, get: () => storage}); }
          catch (_) {
            try { window[name] = storage; } catch (_) {
              try { Object.defineProperty(Window.prototype, name, {configurable: true, get: () => storage}); }
              catch (_) {}
            }
          }
        }
        // Wallpaper Engine keeps the entry URL stable so relative assets survive SPA navigation.
        for (const name of ['pushState', 'replaceState']) {
          try { Object.defineProperty(history, name, {configurable: true, value: () => {}}); }
          catch (_) { try { history[name] = () => {}; } catch (_) {} }
        }
        const deniedDatabaseRequest = () => {
          const request = Object.assign(new EventTarget(), {
            result: undefined, transaction: null, readyState: 'pending', source: null, onsuccess: null, onerror: null,
            onupgradeneeded: null, error: new DOMException('Persistent storage is unavailable', 'SecurityError')
          });
          request.addEventListener('error', event => request.onerror?.call(request, event));
          queueMicrotask(() => {
            request.readyState = 'done';
            request.dispatchEvent(new Event('error', {cancelable: true}));
          });
          return request;
        };
        const memoryDatabase = {open: deniedDatabaseRequest, deleteDatabase: deniedDatabaseRequest,
          cmp: (a, b) => String(a).localeCompare(String(b))};
        try { Object.defineProperty(window, 'indexedDB', {configurable: false, value: memoryDatabase}); }
        catch (_) {
          try { window.indexedDB.open = deniedDatabaseRequest; window.indexedDB.deleteDatabase = deniedDatabaseRequest; }
          catch (_) {}
        }
        for (const name of ['caches']) {
          try { Object.defineProperty(window, name, {configurable: false, value: undefined}); } catch (_) {}
        }
    """.trimIndent()
}
