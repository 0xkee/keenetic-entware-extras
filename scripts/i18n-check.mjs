#!/usr/bin/env node
/**
 * Check the WebUI dictionaries (webui/static/lang) against the texts in the code.
 *
 *   node scripts/i18n-check.mjs              check all languages
 *   node scripts/i18n-check.mjs --list       print all texts as JSON
 *   node scripts/i18n-check.mjs --list de    print the texts missing in one language
 *
 * Missing in ru, unknown texts, wrong {names} or plural forms: error.
 * Missing in another language: warning, the UI shows English.
 */
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import vm from 'node:vm';

const ROOT = `${import.meta.dirname}/..`;
const STATIC = `${ROOT}/webui/static`;
const STRICT = ['ru'];
/** Names and numbers, the same in all languages */
const NOT_TEXT = /^(\d+|[\d:\u2013]+|deflate|geo-split|SmartDNS|WebUI)$/;

const errors = [];
const texts = new Map();  // text -> { plural, where }
const read = (path) => readFileSync(path, 'utf8');
const add = (text, where, plural = false) => {
  if (!text || NOT_TEXT.test(text)) return;
  if (texts.has(text) && texts.get(text).plural !== plural) errors.push(`${where}: used both with t() and tn(): ${text}`);
  texts.set(text, { plural, where });
};

// ── Texts in the code ──
const STR = String.raw`'(?:[^'\\\n]|\\.)*'`;
const literal = (s) => vm.runInNewContext(s);
const files = readdirSync(STATIC).filter((f) => f.endsWith('.js') && f !== 'i18n.js');
for (const file of files) {
  const code = read(`${STATIC}/${file}`);
  const at = (m) => `${file}:${code.slice(0, m.index).split('\n').length}`;
  // t('a'), th('a'), and t(x ? 'a' : 'b')
  for (const m of code.matchAll(new RegExp(String.raw`\b(?:t|th)\((?:[^'()\n]*(?:'\w*'[^'()\n]*)?\?\s*(${STR})\s*:\s*)?(${STR})(\s*\+)?`, 'g'))) {
    if (m[3]) errors.push(`${at(m)}: only a part of the text is translated, use {names}: ${m[2]}`);
    for (const s of [m[1], m[2]]) if (s) add(literal(s), at(m));
  }
  for (const m of code.matchAll(new RegExp(String.raw`\btn\([^,\n]+,\s*(${STR}),\s*(${STR})`, 'g'))) add(literal(m[2]), at(m), true);
}

// ── Texts in the registries, translated when shown ──
const page = { location: { pathname: '/custom/' }, navigator: {}, localStorage: {}, document: { documentElement: {}, addEventListener() {} }, addEventListener() {} };
page.window = page;
vm.createContext(page);
for (const f of ['i18n.js', 'shared.js', 'config-schemas.js']) vm.runInContext(read(`${STATIC}/${f}`), page);
page.EW.SERVICE_APIS.forEach((s) => add(s.desc, 'SERVICE_APIS'));
Object.values(page.EW.UPDATE_ACTIONS).forEach((a) => add(a.tooltip, 'UPDATE_ACTIONS'));
Object.values(page.EW.IFACE_SPECIAL).forEach((s) => add(s, 'IFACE_SPECIAL'));
Object.values(page.EW.FIELD_LABELS).forEach((s) => add(s, 'FIELD_LABELS'));
for (const m of read(`${STATIC}/inject.js`).matchAll(/id: 'dashboard', +label: '([^']+)'/g)) add(m[1], 'CUSTOM_ITEMS');
for (const m of read(`${STATIC}/entware-care.js`).matchAll(/\{ id: '\w+', label: '([^']+)' \}/g)) add(m[1], 'CARE_STEPS');
for (const field of Object.values(page.CONFIG_SCHEMAS).flat()) {
  [field.label, field.hint, field.desc].forEach((s) => add(s, field.key));
  [...(field.options || []), ...(field.presets || []), ...(field.preItems || [])].forEach((o) => [o.label, o.danger].forEach((s) => add(s, field.key)));
}
// Labels of the fields in status JSON are made from their keys: formatKey()
for (const dir of readdirSync(ROOT, { withFileTypes: true }).filter((d) => d.isDirectory())) {
  const path = `${ROOT}/${dir.name}/scripts/status.sh`;
  if (!existsSync(path)) continue;
  for (const m of read(path).matchAll(/status_detail\s+"?([a-z]\w*)/g)) {
    const text = m[1].replace(/_/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
    if (m[1] !== 'uptime' && m[1] !== 'rules') add(text, `${dir.name}/scripts/status.sh`);
  }
}

// ── Dictionaries ──
const dictOf = (lang) => {
  let dict = null;
  const EW_I18N = { add: (code, d) => { if (code === lang) dict = d; } };
  vm.runInNewContext(read(`${STATIC}/lang/${lang}.js`), { EW_I18N });
  if (!dict) throw new Error(`lang/${lang}.js: no EW_I18N.add('${lang}', …)`);
  return dict;
};
const names = (s) => [...new Set(s.match(/\{\w+\}/g) || [])].sort().join(' ');

const list = process.argv.indexOf('--list');
if (list !== -1) {
  const lang = process.argv[list + 1];
  const have = lang ? dictOf(lang) : {};
  console.log(JSON.stringify([...texts].filter(([s]) => !(s in have)).map(([s, { plural }]) => (plural ? [s] : s)), null, 1));
  process.exit(0);
}

for (const lang of page.EW_I18N.LANGS.filter((l) => l !== 'en')) {
  if (!existsSync(`${STATIC}/lang/${lang}.js`)) { errors.push(`lang/${lang}.js: no such file`); continue; }
  const dict = dictOf(lang);
  const forms = new Intl.PluralRules(lang).select(2) === 'few' ? 3 : 2;
  const missing = [];
  for (const [text, { plural, where }] of texts) {
    const got = dict[text];
    if (got === undefined) { missing.push(`${text} (${where})`); continue; }
    if (plural !== Array.isArray(got) || (plural && got.length !== forms)) {
      errors.push(`${lang}: ${plural ? `needs ${forms} plural forms` : 'must be one text'}: ${text}`);
      continue;
    }
    for (const s of [got].flat()) {
      if (!s.trim()) errors.push(`${lang}: empty: ${text}`);
      // "one" may have no number: "The files differ in one place"
      if (names(s) !== names(text) && !(plural && s === got[0])) errors.push(`${lang}: other {names}: ${text}`);
      if (s.split('\n').length !== text.split('\n').length) errors.push(`${lang}: other number of lines: ${text}`);
    }
  }
  for (const text of Object.keys(dict)) if (!texts.has(text)) errors.push(`${lang}: not used in the code: ${text}`);
  if (missing.length && STRICT.includes(lang)) errors.push(...missing.map((s) => `${lang}: no translation: ${s}`));
  else if (missing.length) console.log(`⚠️  ${lang}: ${missing.length} texts without a translation (shown in English): ${missing.slice(0, 3).join('; ')}`);
}

if (errors.length) {
  errors.forEach((e) => console.error(`❌ ${e}`));
  process.exit(1);
}
console.log(`✅ ${texts.size} texts, ${page.EW_I18N.LANGS.length} languages`);
