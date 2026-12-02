// KEEP THE SCREEN AWAKE ON CH 299 (Trello N-099, the web's counterpart of the Apple TV fix for GitHub #343, a049e0a0).
//
// WHY. The weather channel has no video. It draws on a canvas and plays its music through an <audio> element, and a
// browser holds the display awake for a playing, visible <video>, not for audio. Nothing else on the page held the
// screen, so a TV browser could start its screensaver (or the display could sleep) over the forecast.
//
// WHAT. While CH 299 is on screen, hold a screen wake lock (navigator.wakeLock.request('screen')). Let it go when the
// channel changes, the tab is hidden, or the sleep timer has ended playback; take it again when the tab is visible again
// (the browser drops a wake lock when a page is hidden). Where the API is missing (an older TV browser, or a page served
// over plain http: the Wake Lock API needs a secure context, so a Docker tuner opened at http://192.168.x.x has none)
// or the request is refused, do nothing and say nothing.
//
// The rule and the holder live here so a smoke test can hold them without a page.
//
//   const SA = window.NostalgexScreenAwake;
//   SA.wanted({ onWeather, visible, sleepEnded });   // true while CH 299 is on screen: the channel is up, the tab is visible, the sleep timer has not ended it
//   const holder = SA.createHolder(navigator);       // never throws, whatever `navigator` is
//   holder.supported;                                // whether there is an API to ask
//   holder.set(true | false);                        // hold or let go (asking again is fine; it keeps one lock)
//   holder.held();                                   // whether a lock is held right now

(function (global) {
  'use strict';

  /** Whether the screen should be held: the weather channel is the one on screen, the page can be seen, and the sleep timer has not stopped it. */
  function wanted(state) {
    const s = state || {};
    return s.onWeather === true && s.visible === true && s.sleepEnded !== true;
  }

  /**
   * One lock at a time, however often set() is called. A request that is still in flight when the answer changes does not
   * leave a lock behind: its result is let go of when it arrives. A lock the system takes back (the sentinel's
   * 'release' event) is forgotten, and held() says so, until the next set(true) takes one again.
   */
  function createHolder(nav) {
    let api = null;
    try { api = nav && nav.wakeLock && typeof nav.wakeLock.request === 'function' ? nav.wakeLock : null; } catch (e) { api = null; }
    let want = false;
    let sentinel = null;
    let asking = false;

    function forget(s) { if (sentinel === s) sentinel = null; }
    function letGo(s) {
      if (!s) return;
      try { const r = s.release(); if (r && typeof r.catch === 'function') r.catch(() => {}); } catch (e) { /* already gone */ }
    }
    function ask() {
      if (!api || asking || sentinel) return;
      asking = true;
      let p;
      try { p = api.request('screen'); } catch (e) { asking = false; return; }
      Promise.resolve(p).then((s) => {
        asking = false;
        if (!s) return;
        if (!want) { letGo(s); return; }                 // the answer changed while the browser was thinking
        sentinel = s;
        try { if (typeof s.addEventListener === 'function') s.addEventListener('release', () => forget(s)); } catch (e) { /* no event */ }
      }, () => { asking = false; });                      // refused (battery saver, a hidden tab, a permissions policy): quietly nothing
    }
    function set(on) {
      want = on === true;
      if (want) { ask(); return; }
      const s = sentinel;
      sentinel = null;
      letGo(s);
    }
    return { supported: !!api, set, held: () => !!sentinel && sentinel.released !== true };
  }

  const api = { wanted, createHolder };
  global.NostalgexScreenAwake = api;
  if (typeof module !== 'undefined' && typeof module.exports !== 'undefined') module.exports = api;
})(typeof window !== 'undefined' ? window : globalThis);
