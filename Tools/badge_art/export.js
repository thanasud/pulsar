#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');
const art = require('./art.js');

const OUT = path.resolve(__dirname, '..', '..', 'StrandiOS', 'Resources', 'Badges.xcassets');

const SPECIAL_RAW = {
  earlyBird: 1,
  longNight: 2,
  fullyCharged: 3,
  allInOneDay: 4,
  longHaul: 5,
  twoSports: 6,
  activeWeekend: 7,
  comeback: 8,
  newYear: 9,
};

function parseThreshold(label) {
  const m = /^(\d+(?:\.\d+)?)([KM]?)$/.exec(String(label).trim());
  if (!m) throw new Error(`Cannot parse threshold label: ${label}`);
  const mult = m[2] === 'M' ? 1_000_000 : m[2] === 'K' ? 1_000 : 1;
  return Math.round(Number(m[1]) * mult);
}

function cleanSvg(raw) {
  let s = raw
    .replace(/<text[\s\S]*?<\/text>/g, '')
    .replace(/ class="medal-svg"| role="img"| aria-label="[^"]*"/g, '')
    .replace(/width="\d+" height="\d+"/, 'width="40" height="40"');

  // Renumber ids per file so output is byte-identical regardless of render order.
  const ids = new Map();
  s = s.replace(/\bid="([^"]+)"/g, (_, id) => {
    if (!ids.has(id)) ids.set(id, `g${ids.size}`);
    return `id="${ids.get(id)}"`;
  });
  s = s.replace(/url\(#([^)]+)\)/g, (m, id) => (ids.has(id) ? `url(#${ids.get(id)})` : m));
  s = s.replace(/\b((?:xlink:)?href)="#([^"]+)"/g, (m, attr, id) => (ids.has(id) ? `${attr}="#${ids.get(id)}"` : m));

  return s
    .replace(/>\s+</g, '><')
    .replace(/\s{2,}/g, ' ')
    .trim();
}

function writeMedal(name, svg) {
  const dir = path.join(OUT, `${name}.imageset`);
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, `${name}.svg`), cleanSvg(svg));
  fs.writeFileSync(
    path.join(dir, 'Contents.json'),
    JSON.stringify({
      images: [{ filename: `${name}.svg`, idiom: 'universal' }],
      info: { author: 'xcode', version: 1 },
      properties: { 'preserves-vector-representation': true },
    })
  );
}

fs.rmSync(OUT, { recursive: true, force: true });
fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(path.join(OUT, 'Contents.json'), JSON.stringify({ info: { author: 'xcode', version: 1 } }));

for (const family of art.FAMILIES) {
  if (family.isSpecialRep) continue;
  family.levels.forEach((label, i) => {
    writeMedal(`badge-${family.id}-${parseThreshold(label)}`, art.renderFamilyMedal(family.id, i));
  });
  writeMedal(`badge-${family.id}-ahead`, art.renderFamilyMedal(family.id, 0, { earned: false }));
}

for (const day of art.SPECIAL_DAYS) {
  const raw = SPECIAL_RAW[day.id];
  if (!raw) throw new Error(`Unknown special day id: ${day.id}`);
  writeMedal(`badge-specialDays-${raw}`, art.renderSpecialMedal(day.id));
  writeMedal(`badge-specialDays-${raw}-ahead`, art.renderSpecialMedal(day.id, { earned: false }));
}

const foodPath = path.join(__dirname, 'food.js');
if (fs.existsSync(foodPath)) {
  const food = require(foodPath);
  for (const item of food.FOOD) {
    const id = typeof item === 'string' ? item : item.id;
    const key = id.replace(/\./g, '-');
    writeMedal(`badge-food-${key}`, food.renderFoodMedal(id, { earned: true }));
    writeMedal(`badge-food-${key}-ahead`, food.renderFoodMedal(id, { earned: false }));
  }
}
