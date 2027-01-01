'use strict';

// Only used by an explicitly selected private crowd trial. These are fixed
// observations to require from CX, never inputs to the render-size solver.
function select(name) {
  if (!['full', 'internal', 'window'].includes(name)) throw Error('Unknown Alloy crowd control');
  const [width, height] = name === 'window' ? [1720, 685] : [3440, 1369];
  const [renderWidth, renderHeight] = name === 'internal' ? [1720, 684] : [width, height];
  return {
    profile: 'post.aa=fsr\npost.scale=' + (name === 'internal' ? '0.5' : '1') + '\n',
    accepts(samples) {
      if (!Array.isArray(samples) || samples.length !== 2 || !samples.every(s =>
        s?.control === name && s.width === width && s.height === height &&
        s.renderWidth === renderWidth && s.renderHeight === renderHeight &&
        s.shadows === 4 && [s.frame, s.atBudget, s.sun].every(n => Number.isSafeInteger(n) && n >= 0))) return false;
      const [first, last] = samples;
      const frames = last.frame - first.frame;
      return frames > 0 && last.atBudget - first.atBudget === frames && last.sun - first.sun === frames;
    },
  };
}

module.exports = {select};
