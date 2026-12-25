// Renders promo.html into a video: node render.mjs <ar|en> <out.mp4> [wide|tall]
// Needs puppeteer-core, Chrome and ffmpeg (as on GitHub's Ubuntu runners).
import puppeteer from 'puppeteer-core';
import { execFileSync } from 'node:child_process';
import { mkdirSync, rmSync, existsSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const [lang = 'en', out = 'promo-' + lang + '.mp4', format = 'wide'] = process.argv.slice(2);
const here = path.dirname(fileURLToPath(import.meta.url));
const fps = 30;
const frames = path.join(here, 'frames-' + lang + '-' + format);
rmSync(frames, { recursive: true, force: true });
mkdirSync(frames, { recursive: true });

const chrome = ['/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser'].find(existsSync);
const browser = await puppeteer.launch({ executablePath: chrome, headless: true, args: ['--allow-file-access-from-files', '--force-color-profile=srgb', '--hide-scrollbars'] });
const page = await browser.newPage();
const [width, height] = format === 'tall' ? [1080, 1920] : [1920, 1080];
await page.setViewport({ width, height, deviceScaleFactor: 1 });
await page.goto('file://' + path.join(here, 'promo.html') + '?lang=' + lang + '&format=' + format, { waitUntil: 'networkidle0' });
await page.evaluate(async () => { await document.fonts.ready; await Promise.all([...document.images].map(i => i.decode().catch(() => {}))); });
const duration = await page.evaluate(() => window.DURATION);
const total = Math.round(duration * fps);
for (let i = 0; i < total; i++) {
  await page.evaluate(t => window.seek(t), i / fps);
  await page.screenshot({ path: path.join(frames, String(i).padStart(5, '0') + '.jpg'), type: 'jpeg', quality: 94 });
  if (i % 150 === 0) console.log(lang, format, i, '/', total);
}
await browser.close();

// Music: a soft pad (Am F C G) over a gentle bass pulse at 92 bpm.
const chords = [[110, 220, 261.63, 329.63], [87.31, 174.61, 220, 261.63], [130.81, 261.63, 329.63, 392], [98, 196, 246.94, 293.66]];
const bar = 60 / 92 * 4;
const pick = k => chords.reduceRight((acc, c, i) => 'if(eq(mod(floor(t/' + bar.toFixed(4) + ')\\,4)\\,' + i + ')\\,' + c[k] + '\\,' + acc + ')', chords[0][k]);
const env = 'pow(sin(PI*mod(t\\,' + bar.toFixed(4) + ')/' + bar.toFixed(4) + ')\\,0.6)';
const pulse = 'exp(-4*mod(t\\,' + (60 / 92).toFixed(4) + '))';
const voice = (k, a) => a + '*' + env + '*(sin(2*PI*' + pick(k) + '*t)+0.6*sin(2*PI*' + pick(k) + '*1.003*t))';
const expr = '0.22*' + pulse + '*sin(2*PI*' + pick(0) + '*t)+' + [voice(1, 0.09), voice(2, 0.07), voice(3, 0.06)].join('+');
const graph = 'aevalsrc=' + expr + ':s=48000:d=' + duration + ',lowpass=f=2600,aecho=0.8:0.7:220|440:0.25|0.15,afade=t=in:d=1.5,afade=t=out:st=' + (duration - 2.5) + ':d=2.5,loudnorm=I=-18[a]';
const script = path.join(here, 'music-' + lang + '-' + format + '.txt');
writeFileSync(script, graph);
execFileSync('ffmpeg', ['-y', '-v', 'error', '-framerate', String(fps), '-i', path.join(frames, '%05d.jpg'), '-filter_complex_script', script, '-map', '0:v', '-map', '[a]',
  '-c:v', 'libx264', '-preset', 'slow', '-crf', '18', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', '-shortest', out], { stdio: 'inherit' });
console.log('wrote', out);
