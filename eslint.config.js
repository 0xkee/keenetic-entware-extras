/**
 * ESLint for the WebUI: errors only, no code style.
 */

import { readFileSync } from 'node:fs';
import js from '@eslint/js';
import globals from 'globals';

const STATIC = `${import.meta.dirname}/webui/static`;

/** Scripts of index.html share one global scope: a function of one file is called from another */
const pageScripts = [...readFileSync(`${STATIC}/index.html`, 'utf8').matchAll(/<script src="([\w-]+\.js)"/g)].map((m) => m[1]);
const pageGlobals = Object.fromEntries(
  pageScripts
    .flatMap((file) => [...readFileSync(`${STATIC}/${file}`, 'utf8').matchAll(/^(?:async )?(?:function|var|let|const) ([\w$]+)/gm)])
    .map((m) => [m[1], 'writable']),
);

export default [
  js.configs.recommended,
  {
    files: ['webui/static/*.js', 'webui/static/lang/*.js'],
    languageOptions: { sourceType: 'script', globals: { ...globals.browser, EW: 'readonly', EW_I18N: 'readonly' } },
    rules: {
      // Top-level names may be used by another file, so only local ones are checked
      'no-unused-vars': ['error', { vars: 'local', args: 'none', caughtErrors: 'none' }],
      // Default values before the branches that set them are fine
      'no-useless-assignment': 'off',
      'no-redeclare': ['error', { builtinGlobals: false }],
      'no-empty': ['error', { allowEmptyCatch: true }],
    },
  },
  {
    files: pageScripts.map((file) => `webui/static/${file}`),
    languageOptions: { globals: pageGlobals },
  },
];
