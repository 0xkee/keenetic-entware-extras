/**
 * Stylelint for the WebUI: errors only, no code style.
 */

export default {
  extends: 'stylelint-config-recommended',
  rules: {
    // Rules are grouped by component, not by specificity
    'no-descending-specificity': null,
  },
};
