#!/usr/bin/env node
/**
 * Holds the Android TV page honest. The page (android.html) is public, and since 2026-12-01 so is the
 * Google Play listing (in production since Android release 18, 2026-12-21; it was an open beta before).
 * While the listing is public the page must link to exactly
 * playUrl and must not say Coming soon, carry a testing or join link, or show a date.
 *
 * content/android.json says "playLive": true while the Play listing is public. While it is false this
 * fails when:
 *   - android.html, its /android footer link on the other pages, its sitemap line, its vite input or its
 *     vercel rewrite are missing;
 *   - any public page, llms.txt or the README has a Play store link or a Play testing (join) link;
 *   - android.html says "beta", has a button pointing at a placeholder, or carries a year/month date;
 *   - android.html has a call-to-action button other than the Sign up to stay notified form (the site's
 *     own /api/subscribe form, tagged android_notify), which is what stands in for a Play button.
 * When "playLive" is true it wants playUrl to be the Play listing for com.muellhaus.nostalgex and the
 * page, the home tile and the announcement bar to be the ones that say so (see below).
 *
 * Runs as part of `npm test`.
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(ROOT, p), 'utf8');
const cfg = JSON.parse(read('content/android.json'));
const failures = [];

const pages = fs.readdirSync(ROOT).filter((f) => f.endsWith('.html'));
const PLAY_LINK = /play\.google\.com\/(?:store\/apps|apps\/testing|apps\/internaltest)/;
const page = read('android.html');

// The page, and everything that points at it.
for (const f of pages.filter((f) => !['android.html', 'privacy.html', 'terms.html', '404.html', 'web-tuner.html', 'plex-tuner.html'].includes(f))) {
  if (!/href="\/android">Android TV<\/a>/.test(read(f))) failures.push(`${f} has no Android TV footer link`);
}
if (!/href="\/android">Android TV<\/a>/.test(read('scripts/site-chrome.mjs'))) failures.push('scripts/site-chrome.mjs has no Android TV footer link');
if (!/nostalgex\.app\/android</.test(read('public/sitemap.xml'))) failures.push('public/sitemap.xml has no /android line');
if (!/android: resolve\(__dirname, 'android\.html'\)/.test(read('vite.config.js'))) failures.push('vite.config.js does not build android.html');
if (!/"source": "\/android"/.test(read('vercel.json'))) failures.push('vercel.json has no /android rewrite');
if (!/href="\/android"/.test(read('index.html'))) failures.push('index.html has no Android TV tile');

if (cfg.playLive === true) {
  if (!/^https:\/\/play\.google\.com\/store\/apps\/details\?id=com\.muellhaus\.nostalgex/.test(cfg.playUrl || '')) {
    failures.push('android.json says playLive: true but playUrl is not the Play listing for com.muellhaus.nostalgex');
  } else if (!page.includes(`href="${cfg.playUrl.replaceAll('&', '&amp;')}"`) && !page.includes(`href="${cfg.playUrl}"`)) {
    failures.push('android.html does not link to playUrl');
  }
  const body = page.replace(/<!--[\s\S]*?-->/g, '');
  if (/\bbeta\b/i.test(body)) failures.push('android.html still says beta (the app has been in production since release 18)');
  if (/coming soon|stay notified|PLAY_URL|TODO\(marketing\)/i.test(body)) failures.push('android.html still has Coming soon, a notify form, a placeholder or a TODO');
  if (/\b120\+/.test(body)) failures.push('android.html says 120+ channels, the site says 130+');
  if (/\b(20\d\d|january|february|march|april|may \d|june|july|august|september|october|november|december)\b/i.test(body.replace(/<(script|style)[\s\S]*?<\/\1>/g, '').replace(/<[^>]+>/g, ' '))) {
    failures.push('android.html shows a date');
  }
  const mainLive = body.slice(body.indexOf('<main'), body.indexOf('</main>'));
  if (!new RegExp('<a class="btn[^>]*href="' + cfg.playUrl.replace(/[.?]/g, '\\$&') + '"').test(mainLive)) failures.push('android.html has no Google Play button in the page body');
  if (!/<h1>[\s\S]*?<span class="cta-sticker"[^>]*>New<\/span>[\s\S]*?<\/h1>/.test(body)) failures.push('android.html has no New sticker on the headline');
  if (!/<img[^>]*src="\/screens\/android-[^"]*"[\s\S]*?<img[^>]*src="\/screens\/android-/.test(body)) failures.push('android.html has fewer than two Android screenshots (the hero and the feature list)');
  const home = read('index.html');
  if (!/class="tile tile--orange" href="\/android">[\s\S]*?tile-mark[\s\S]*?<span class="cta-sticker">New<\/span>/.test(home)) failures.push('index.html Android tile has no icon or no New sticker');
  if (/Open beta on Google Play/i.test(home)) failures.push('index.html still calls the Android app an open beta');
  if (/tile--soon" href="\/android"|Coming soon/i.test(home)) failures.push('index.html still has Android TV as Coming soon');
  for (const f of [...pages, 'public/llms.txt', 'README.md']) {
    if (/play\.google\.com\/apps\/(?:testing|internaltest)/.test(read(f))) failures.push(`${f} has a Play testing (join) link`);
  }
} else {
  if (cfg.playUrl !== null) failures.push('android.json has a playUrl while playLive is false');
  for (const f of [...pages, 'public/llms.txt', 'README.md']) {
    if (PLAY_LINK.test(read(f))) failures.push(`${f} has a Google Play link while playLive is false`);
  }
  if (/PLAY_URL/.test(page)) failures.push('android.html has a PLAY_URL placeholder');
  const main = page.slice(page.indexOf('<main'), page.indexOf('</main>'));
  const forms = main.match(/<form class="subscribe-form js-subscribe-form" data-signup-source="android_notify"/g) || [];
  if (forms.length < 1) failures.push('android.html has no Sign up to stay notified form in place of a Play button');
  if (/<a class="btn/.test(main)) failures.push('android.html has a link button in the page body while playLive is false');
  if (!(main.match(/Sign up to stay notified<\/button>/g) || []).length) failures.push('the sign-up button does not say Sign up to stay notified');
  if (/\bbeta\b/i.test(page.replace(/<!--[\s\S]*?-->/g, ''))) failures.push('android.html says beta');
  if (/\b(20\d\d|january|february|march|april|may \d|june|july|august|september|october|november|december)\b/i.test(page.replace(/<!--[\s\S]*?-->/g, '').replace(/<(script|style)[\s\S]*?<\/\1>/g, '').replace(/<[^>]+>/g, ' '))) {
    failures.push('android.html shows a date');
  }
}
if (/contributor|owenvoke|owen\b/i.test(page.replace(/<!--[\s\S]*?-->/g, ''))) failures.push('android.html names a contributor');

console.log(`android-section-check: page live, Play ${cfg.playLive ? 'link set' : 'link absent'}. ${failures.length ? 'FAILED' : 'OK'}`);
if (failures.length) {
  for (const f of failures) console.error(`  ${f}`);
  process.exit(1);
}
