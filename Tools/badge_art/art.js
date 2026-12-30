// The badge art of Rhova: every medal is built here from parts. No dependencies; runs in a page and in node.
(() => {
  'use strict';

  let UID_COUNTER = 0;
  function uid(prefix) {
    UID_COUNTER += 1;
    return `${prefix}_${UID_COUNTER}`;
  }

  // =========================================================================
  // FAMILY & SPECIAL DAY METADATA
  // =========================================================================
  const FAMILIES = [
    { id: 'dailySteps',      name: 'Steps in a day',            levels: ['10K','15K','20K','25K','30K','40K'],               mid: 2, shape: 'arch' },
    { id: 'lifetimeSteps',   name: 'Steps in total',            levels: ['100K','250K','500K','1M','2.5M','5M','10M','25M'], mid: 3, shape: 'panorama' },
    { id: 'stepStreak',      name: 'Step goal streak',          levels: ['3','7','14','30','60','100','200','365'],          mid: 3, shape: 'tent' },
    { id: 'weeksReached',    name: 'Weekly goals reached',      levels: ['1','5','10','25','52','100'],                      mid: 2, shape: 'wave' },
    { id: 'workouts',        name: 'Workouts',                  levels: ['10','25','50','100','250','500','1K'],             mid: 3, shape: 'tallGate' },
    { id: 'trainingWeeks',   name: 'Training weeks in a row',   levels: ['2','4','8','12','26','52'],                        mid: 3, shape: 'keystoneBridge' },
    { id: 'trainingHours',   name: 'Hours of training',         levels: ['10','25','50','100','250','500','1K'],             mid: 3, shape: 'dome' },
    { id: 'distance',        name: 'Kilometres in total',       levels: ['10','50','100','250','500','1K','2.5K'],           mid: 3, shape: 'waystone' },
    { id: 'sports',          name: 'Different sports',          levels: ['2','3','5','8','10'],                              mid: 2, shape: 'trefoil' },
    { id: 'weightLifted',    name: 'Tonnes lifted',             levels: ['10','50','100','250','500','1K','2.5K'],           mid: 3, shape: 'kiln' },
    { id: 'strengthRecords', name: 'Strength records',          levels: ['1','5','10','25','50','100'],                      mid: 2, shape: 'obelisk' },
    { id: 'goodNights',      name: 'Nights of 7 hours',         levels: ['1','7','30','60','100','200','365'],               mid: 3, shape: 'moongate' },
    { id: 'nightStreak',     name: 'Nights of 7 h in a row',    levels: ['3','5','7','14','21','30'],                        mid: 2, shape: 'lancet' },
    { id: 'highRecovery',    name: 'High recovery days',        levels: ['1','10','25','50','100','200'],                    mid: 2, shape: 'leaf' },
    { id: 'daysWorn',        name: 'Days with the strap',       levels: ['7','30','100','200','365','730'],                  mid: 2, shape: 'porthole' },
    { id: 'specialDays',     name: 'Special days',              levels: [''],                                                mid: 0, shape: 'dawnArch', isSpecialRep: true }
  ];

  const SPECIAL_DAYS = [
    { id: 'earlyBird',     name: 'Early bird',       sub: 'Before 7 am',        shape: 'dawnArch' },
    { id: 'longNight',     name: 'Long night',       sub: '9 h of sleep',       shape: 'ovalAlcove' },
    { id: 'fullyCharged',  name: 'Fully charged',    sub: 'Recovery 90+',       shape: 'budArch' },
    { id: 'allInOneDay',   name: 'All in one day',   sub: 'Steps, train, sleep',shape: 'triArch' },
    { id: 'longHaul',      name: 'Long haul',        sub: '2 h workout',        shape: 'canyonKey' },
    { id: 'twoSports',     name: 'Two sports',       sub: 'In one day',         shape: 'diptych' },
    { id: 'activeWeekend', name: 'Active weekend',   sub: 'Sat & Sun',          shape: 'coastArch' },
    { id: 'comeback',      name: 'Comeback',         sub: 'After 2 weeks',      shape: 'cleftArch' },
    { id: 'newYear',       name: 'New year',         sub: '1 January',          shape: 'pagoda' }
  ];

  // =========================================================================
  // WINDOW SILHOUETTE ARCHITECTURE (Round 2 refined proportions)
  // =========================================================================
  const SHAPES = {
    arch: {
      outer: 'M 40 212 L 40 108 A 80 80 0 0 1 200 108 L 200 212 Q 200 220 190 220 L 50 220 Q 40 220 40 212 Z',
      inner: 'M 52 204 L 52 108 A 68 68 0 0 1 188 108 L 188 204 Q 188 208 183 208 L 57 208 Q 52 208 52 204 Z',
      plaque: { y: 170, h: 42, w: 112, rx: 14 }
    },
    panorama: {
      outer: 'M 120 48 C 188 48 226 82 226 130 C 226 178 190 216 120 216 C 50 216 14 178 14 130 C 14 82 52 48 120 48 Z',
      inner: 'M 120 61 C 180 61 213 90 213 130 C 213 170 181 203 120 203 C 59 203 27 170 27 130 C 27 90 60 61 120 61 Z',
      plaque: { y: 170, h: 42, w: 114, rx: 10 }
    },
    tent: {
      outer: 'M 114 27 Q 120 19 126 27 L 214 202 Q 219 216 203 218 L 37 218 Q 21 216 26 202 Z',
      inner: 'M 120 45 L 198 201 Q 200 206 194 206 L 46 206 Q 40 206 42 201 Z',
      plaque: { y: 170, h: 42, w: 108, rx: 12 }
    },
    wave: {
      outer: 'M 32 146 C 28 84 68 30 130 24 C 174 20 204 42 210 66 C 194 56 176 58 168 70 C 196 80 214 108 214 144 C 214 192 176 220 120 220 C 64 220 36 192 32 146 Z',
      inner: 'M 44 144 C 42 94 76 46 130 38 C 162 34 184 46 192 58 C 176 54 158 62 155 75 C 183 84 201 110 201 143 C 201 184 168 208 120 208 C 72 208 46 184 44 144 Z',
      plaque: { y: 170, h: 42, w: 112, rx: 18 }
    },
    tallGate: {
      outer: 'M 22 44 Q 120 22 218 44 L 214 62 L 194 62 L 194 204 L 204 208 L 204 220 L 36 220 L 36 208 L 46 204 L 46 62 L 26 62 Z',
      inner: 'M 58 62 L 182 62 L 182 205 L 58 205 Z',
      plaque: { y: 170, h: 42, w: 112, rx: 8 }
    },
    // Refined Round 2: graceful arched bridge cornice with raised central keystone (not chunky box!)
    keystoneBridge: {
      outer: 'M 103 24 L 137 24 L 142 38 Q 186 42 218 60 L 216 74 L 204 78 L 200 206 Q 200 218 188 218 L 52 218 Q 40 218 40 206 L 36 78 L 24 74 L 22 60 Q 54 42 98 38 Z',
      inner: 'M 50 204 L 50 88 Q 120 48 190 88 L 190 204 Z',
      plaque: { y: 168, h: 42, w: 112, rx: 10 }
    },
    dome: {
      outer: 'M 22 138 A 98 98 0 0 1 218 138 L 224 144 L 224 204 Q 224 216 212 216 L 28 216 Q 16 216 16 204 L 16 144 Z',
      inner: 'M 36 138 A 84 84 0 0 1 204 138 L 204 198 Q 204 203 198 203 L 42 203 Q 36 203 36 198 Z',
      plaque: { y: 166, h: 42, w: 114, rx: 14 }
    },
    waystone: {
      outer: 'M 24 94 C 24 44 68 30 120 30 C 172 30 216 44 216 94 L 194 204 Q 191 218 176 218 L 64 218 Q 49 218 46 204 Z',
      inner: 'M 37 94 C 37 54 74 43 120 43 C 166 43 203 54 203 94 L 184 201 Q 182 206 175 206 L 65 206 Q 58 206 56 201 Z',
      plaque: { y: 170, h: 42, w: 112, rx: 14 }
    },
    trefoil: {
      outer: 'M 120 24 A 52 52 0 0 1 169 92 A 50 50 0 0 1 190 198 Q 184 218 164 218 L 76 218 Q 56 218 50 198 A 50 50 0 0 1 71 92 A 52 52 0 0 1 120 24 Z',
      inner: 'M 120 36 A 40 40 0 0 1 157 96 A 38 38 0 0 1 178 192 Q 174 206 160 206 L 80 206 Q 66 206 62 192 A 38 38 0 0 1 83 96 A 40 40 0 0 1 120 36 Z',
      plaque: { y: 170, h: 42, w: 108, rx: 16 }
    },
    kiln: {
      outer: 'M 80 28 L 160 28 L 212 78 L 214 198 L 204 204 L 204 218 L 36 218 L 36 204 L 26 198 L 28 78 Z',
      inner: 'M 86 42 L 154 42 L 198 85 L 200 198 Q 200 204 194 204 L 46 204 Q 40 204 40 198 L 42 85 Z',
      plaque: { y: 170, h: 42, w: 114, rx: 8 }
    },
    obelisk: {
      outer: 'M 120 18 L 186 64 L 176 204 L 186 210 L 186 220 L 54 220 L 54 210 L 64 204 L 54 64 Z',
      inner: 'M 120 34 L 173 70 L 164 204 L 76 204 L 67 70 Z',
      plaque: { y: 170, h: 42, w: 108, rx: 8 }
    },
    moongate: {
      outer: 'M 54 172 A 88 88 0 1 1 186 172 L 196 202 Q 198 218 182 218 L 58 218 Q 42 218 44 202 Z',
      inner: 'M 65 166 A 75 75 0 1 1 175 166 L 180 202 Q 181 206 176 206 L 64 206 Q 59 206 60 202 Z',
      plaque: { y: 172, h: 42, w: 112, rx: 18 }
    },
    lancet: {
      outer: 'M 120 20 Q 196 58 196 132 L 196 208 Q 196 220 184 220 L 56 220 Q 44 220 44 208 L 44 132 Q 44 58 120 20 Z',
      inner: 'M 120 35 Q 183 68 183 134 L 183 203 Q 183 208 178 208 L 62 208 Q 57 208 57 203 L 57 134 Q 57 68 120 35 Z',
      plaque: { y: 170, h: 42, w: 108, rx: 14 }
    },
    leaf: {
      outer: 'M 120 20 C 178 52 210 98 204 148 C 198 188 166 212 127 216 L 125 227 Q 120 230 115 227 L 113 216 C 74 212 42 188 36 148 C 30 98 62 52 120 20 Z',
      inner: 'M 120 35 C 169 63 196 103 191 146 C 186 182 158 202 120 205 C 82 202 54 182 49 146 C 44 103 71 63 120 35 Z',
      plaque: { y: 168, h: 42, w: 106, rx: 18 }
    },
    porthole: {
      outer: 'M 106 32 L 134 32 L 138 40 A 84 84 0 0 1 202 104 L 212 108 L 212 136 L 202 140 A 84 84 0 0 1 138 204 L 134 214 L 106 214 L 102 204 A 84 84 0 0 1 38 140 L 28 136 L 28 108 L 38 104 A 84 84 0 0 1 102 40 Z',
      inner: 'M 120 51 A 71 71 0 1 1 119.9 51 Z',
      plaque: { y: 170, h: 42, w: 112, rx: 18 },
      rivets: [[60,62],[180,62],[60,182],[180,182]]
    },

    // --- 9 Special Day Keepsake Windows (tall balanced silhouettes, no number sill) ---
    dawnArch: { // Redesigned Early Bird: tall proud flared sunrise arch!
      outer: 'M 32 120 A 88 88 0 0 1 208 120 L 214 134 L 204 206 Q 202 218 188 218 L 52 218 Q 38 218 36 206 L 26 134 Z',
      inner: 'M 45 120 A 75 75 0 0 1 195 120 L 199 132 L 191 201 Q 190 206 184 206 L 56 206 Q 50 206 49 201 L 41 132 Z'
    },
    ovalAlcove: {
      outer: 'M 120 26 C 176 26 206 68 206 124 C 206 180 176 218 120 218 C 64 218 34 180 34 124 C 34 68 64 26 120 26 Z',
      inner: 'M 120 39 C 167 39 193 74 193 124 C 193 174 167 205 120 205 C 73 205 47 174 47 124 C 47 74 73 39 120 39 Z'
    },
    budArch: {
      outer: 'M 120 22 C 172 44 202 88 200 144 C 198 190 168 218 120 218 C 72 218 42 190 40 144 C 38 88 68 44 120 22 Z',
      inner: 'M 120 36 C 163 56 188 94 187 143 C 185 182 160 205 120 205 C 80 205 55 182 53 143 C 52 94 77 56 120 36 Z'
    },
    triArch: {
      outer: 'M 120 22 Q 158 22 166 56 Q 212 62 212 112 L 212 204 Q 212 218 198 218 L 42 218 Q 28 218 28 204 L 28 112 Q 28 62 74 56 Q 82 22 120 22 Z',
      inner: 'M 120 35 Q 151 35 158 66 Q 199 72 199 114 L 199 201 Q 199 206 194 206 L 46 206 Q 41 206 41 201 L 41 114 Q 41 72 82 66 Q 89 35 120 35 Z'
    },
    canyonKey: {
      outer: 'M 42 96 A 78 78 0 0 1 198 96 L 184 148 L 194 206 Q 196 218 182 218 L 58 218 Q 44 218 46 206 L 56 148 Z',
      inner: 'M 55 96 A 65 65 0 0 1 185 96 L 171 148 L 180 201 Q 181 206 176 206 L 64 206 Q 59 206 60 201 L 69 148 Z'
    },
    diptych: {
      outer: 'M 28 96 A 48 48 0 0 1 120 78 A 48 48 0 0 1 212 96 L 212 204 Q 212 218 198 218 L 42 218 Q 28 218 28 204 Z',
      inner: 'M 41 96 A 38 38 0 0 1 115 84 L 120 94 L 125 84 A 38 38 0 0 1 199 96 L 199 202 Q 199 206 194 206 L 46 206 Q 41 206 41 202 Z'
    },
    coastArch: { // Redesigned Active Weekend: wide sunny coastal veranda window (zero cartoon face!)
      outer: 'M 26 106 C 26 52 68 28 120 28 C 172 28 214 52 214 106 L 208 204 Q 206 218 190 218 L 50 218 Q 34 218 32 204 Z',
      inner: 'M 39 106 C 39 62 76 41 120 41 C 164 41 201 62 201 106 L 195 201 Q 194 206 188 206 L 52 206 Q 46 206 45 201 Z'
    },
    cleftArch: {
      outer: 'M 42 212 L 42 104 Q 42 46 102 30 L 120 52 L 138 30 Q 198 46 198 104 L 198 212 Q 198 220 188 220 L 52 220 Q 42 220 42 212 Z',
      inner: 'M 54 204 L 54 106 Q 54 58 100 45 L 120 68 L 140 45 Q 186 58 186 106 L 186 204 Q 186 208 181 208 L 59 208 Q 54 208 54 204 Z'
    },
    pagoda: {
      outer: 'M 18 76 Q 70 68 120 26 Q 170 68 222 76 L 210 92 L 196 92 L 196 206 Q 196 218 184 218 L 56 218 Q 44 218 44 206 L 44 92 L 30 92 Z',
      inner: 'M 56 90 Q 90 76 120 44 Q 150 76 184 90 L 184 203 Q 184 206 180 206 L 60 206 Q 56 206 56 203 Z'
    }
  };

  // =========================================================================
  // FRAME MATERIAL PALETTES (5 honest material steps per world)
  // =========================================================================
  const FRAME_THEMES = {
    alpine: [
      { hi: '#7E97B8', mid: '#3E5472', lo: '#1C293D', rim: '#0A101A', plaque: '#0B182C', plaqueStroke: '#5E80AC' },
      { hi: '#9CBCE0', mid: '#486C9B', lo: '#1E314D', rim: '#0A101A', plaque: '#0A1A33', plaqueStroke: '#6FA3DC' },
      { hi: '#C7DDF6', mid: '#5D86BA', lo: '#243C5E', rim: '#0A101A', plaque: '#0A1E3D', plaqueStroke: '#96C5F7' },
      { hi: '#E8F2FF', mid: '#78A3D6', lo: '#2D486E', rim: '#0A101A', plaque: '#0B2042', plaqueStroke: '#B8D9FF' },
      { hi: '#FFF3D4', mid: '#B9C8E4', lo: '#385178', rim: '#0A101A', plaque: '#0A1A38', plaqueStroke: '#FFE099' }
    ],
    ocean: [
      { hi: '#6CA2BD', mid: '#2D607D', lo: '#122E42', rim: '#08141F', plaque: '#082036', plaqueStroke: '#4FA3C4' },
      { hi: '#8CC4DE', mid: '#32789E', lo: '#153852', rim: '#08141F', plaque: '#08243E', plaqueStroke: '#68C2E0' },
      { hi: '#B9E3F5', mid: '#3B90BC', lo: '#184363', rim: '#08141F', plaque: '#092847', plaqueStroke: '#8AD9F2' },
      { hi: '#DFEFF7', mid: '#55A6CE', lo: '#1E4F75', rim: '#08141F', plaque: '#09294B', plaqueStroke: '#B8ECFA' },
      { hi: '#FFF0C8', mid: '#70B8D8', lo: '#20527A', rim: '#08141F', plaque: '#082442', plaqueStroke: '#FFD980' }
    ],
    forge: [
      { hi: '#8A7675', mid: '#4D3E3F', lo: '#241B1D', rim: '#110C0D', plaque: '#1A1112', plaqueStroke: '#7A5448' },
      { hi: '#AD7F65', mid: '#664338', lo: '#2C1C19', rim: '#110C0D', plaque: '#1E1210', plaqueStroke: '#B56B45' },
      { hi: '#D6945C', mid: '#864A2B', lo: '#381E15', rim: '#110C0D', plaque: '#21120E', plaqueStroke: '#E08C45' },
      { hi: '#F4BC70', mid: '#A65C26', lo: '#422214', rim: '#110C0D', plaque: '#24120B', plaqueStroke: '#FFB85C' },
      { hi: '#FFE5A6', mid: '#CE7C28', lo: '#4E2612', rim: '#110C0D', plaque: '#221008', plaqueStroke: '#FFE08A' }
    ],
    canyon: [
      { hi: '#B08568', mid: '#6B4330', lo: '#331D15', rim: '#160B07', plaque: '#24110A', plaqueStroke: '#A36B4B' },
      { hi: '#CE966C', mid: '#874D2E', lo: '#3F2115', rim: '#160B07', plaque: '#28120A', plaqueStroke: '#CA814C' },
      { hi: '#E8AD72', mid: '#A65D2B', lo: '#4C2614', rim: '#160B07', plaque: '#2B140A', plaqueStroke: '#ED9D52' },
      { hi: '#F8CA82', mid: '#C26F2B', lo: '#572B14', rim: '#160B07', plaque: '#2D1408', plaqueStroke: '#FFBE61' },
      { hi: '#FFE8B0', mid: '#D6832E', lo: '#623015', rim: '#160B07', plaque: '#281208', plaqueStroke: '#FFE291' }
    ],
    sleep: [
      { hi: '#8C7FB8', mid: '#4C417D', lo: '#221C40', rim: '#0D091D', plaque: '#130E2B', plaqueStroke: '#7A6CB8' },
      { hi: '#A89AD6', mid: '#5D4E99', lo: '#29204F', rim: '#0D091D', plaque: '#150F33', plaqueStroke: '#9787D6' },
      { hi: '#C5B8F0', mid: '#725EB5', lo: '#31265E', rim: '#0D091D', plaque: '#17113A', plaqueStroke: '#B6A3F5' },
      { hi: '#DFD6FF', mid: '#8972CC', lo: '#392B6E', rim: '#0D091D', plaque: '#16103B', plaqueStroke: '#D5C7FF' },
      { hi: '#FFF0C2', mid: '#A48CFF', lo: '#402F7D', rim: '#0D091D', plaque: '#140E36', plaqueStroke: '#FFE194' }
    ],
    recovery: [
      { hi: '#73AD8A', mid: '#34694B', lo: '#143322', rim: '#07170E', plaque: '#092416', plaqueStroke: '#52A373' },
      { hi: '#8BC9A0', mid: '#398056', lo: '#163D27', rim: '#07170E', plaque: '#0A2919', plaqueStroke: '#66C78A' },
      { hi: '#ADE3BC', mid: '#409B64', lo: '#19492E', rim: '#07170E', plaque: '#0A2E1B', plaqueStroke: '#83E3A4' },
      { hi: '#CFF5D8', mid: '#4BB372', lo: '#1D5635', rim: '#07170E', plaque: '#09301C', plaqueStroke: '#A7F5BE' },
      { hi: '#EEFFE4', mid: '#63C985', lo: '#22613C', rim: '#07170E', plaque: '#082B18', plaqueStroke: '#D7FFB8' }
    ],
    brass: [
      { hi: '#9C8E72', mid: '#5D523E', lo: '#2B261C', rim: '#110F0B', plaque: '#121E32', plaqueStroke: '#8E8063' },
      { hi: '#BAA57C', mid: '#756343', lo: '#362D1E', rim: '#110F0B', plaque: '#10213B', plaqueStroke: '#B59E70' },
      { hi: '#D9BE87', mid: '#8F7648', lo: '#41341F', rim: '#110F0B', plaque: '#0E2442', plaqueStroke: '#D6B87A' },
      { hi: '#F0D799', mid: '#AB8A4E', lo: '#4E3D22', rim: '#110F0B', plaque: '#0D2647', plaqueStroke: '#F2D38D' },
      { hi: '#FFF0BE', mid: '#C8A054', lo: '#5B4522', rim: '#110F0B', plaque: '#0C2240', plaqueStroke: '#FFE599' }
    ],
    unearned: {
      hi: '#626A7D', mid: '#3D4454', lo: '#232833', rim: '#101218', plaque: '#171B24', plaqueStroke: '#4D5569'
    }
  };

  function getStage(idx, total) {
    if (total <= 1) return 3;
    const t = idx / (total - 1);
    if (t <= 0.15) return 0;
    if (t <= 0.38) return 1;
    if (t <= 0.62) return 2;
    if (t <= 0.90) return 3;
    return 4;
  }

  function lerp(a, b, t) { return a + (b - a) * t; }

  // =========================================================================
  // CORE MEDAL COMPOSER (strictly allowed SVG primitives only)
  // =========================================================================
  function composeMedal({ shapeKey, themeKey, stage, label, earned, sceneFn, special, size = 112 }) {
    const sh = SHAPES[shapeKey];
    const clipId = uid('clip');
    const frameGradId = uid('fg');
    const innerRimId = uid('ir');
    const plaqueGradId = uid('pg');

    const mat = earned
      ? (Array.isArray(FRAME_THEMES[themeKey]) ? FRAME_THEMES[themeKey][Math.min(4, Math.max(0, stage))] : FRAME_THEMES[themeKey])
      : FRAME_THEMES.unearned;

    const scene = sceneFn();

    let frameOrnaments = '';
    if (sh.rivets) {
      for (const [rx, ry] of sh.rivets) {
        frameOrnaments += `<circle cx="${rx}" cy="${ry}" r="3.4" fill="${mat.lo}" stroke="${mat.hi}" stroke-width="1.2"/>`;
      }
    }
    if (earned && stage >= 3 && !special) {
      frameOrnaments += `<path d="${sh.inner}" fill="none" stroke="${mat.hi}" stroke-width="1.4" opacity="${stage === 4 ? '0.68' : '0.42'}"/>`;
    }
    if (earned && stage >= 2 && shapeKey === 'keystoneBridge') {
      frameOrnaments += `<polygon points="107,28 133,28 136,41 104,41" fill="${mat.hi}" opacity="0.52"/>`;
    }

    let plaqueMarkup = '';
    if (!special && sh.plaque && label !== '') {
      const p = sh.plaque;
      const px = 120 - p.w / 2;
      const py = p.y;
      const len = String(label).length;
      const fontSize = len <= 2 ? 37 : (len === 3 ? 34 : 29);
      const textFill = earned ? '#FFFFFF' : '#A4AEC2';
      const plaqueFill = earned ? `url(#${plaqueGradId})` : '#171B24';
      const plaqueStroke = earned ? mat.plaqueStroke : '#4C556A';
      plaqueMarkup = `
        <g>
          <rect x="${px - 2}" y="${py - 2}" width="${p.w + 4}" height="${p.h + 4}" rx="${p.rx + 2}" fill="${mat.rim}" opacity="0.88"/>
          <rect x="${px}" y="${py}" width="${p.w}" height="${p.h}" rx="${p.rx}" fill="${plaqueFill}" stroke="${plaqueStroke}" stroke-width="2.2"/>
          <line x1="${px + p.rx}" y1="${py + 2.2}" x2="${px + p.w - p.rx}" y2="${py + 2.2}" stroke="#FFFFFF" stroke-width="1.1" opacity="${earned ? '0.26' : '0.14'}"/>
          <text x="120" y="${py + p.h * 0.5 + fontSize * 0.36}" text-anchor="middle" fill="${textFill}" font-family="ui-rounded, 'SF Pro Rounded', 'Hiragino Maru Gothic ProN', 'Arial Rounded MT Bold', system-ui, sans-serif" font-size="${fontSize}" font-weight="800" letter-spacing="${len >= 4 ? '-0.6' : '-0.2'}">${label}</text>
        </g>`;
    }

    return `<svg class="medal-svg" width="${size}" height="${size}" viewBox="0 0 240 240" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="${label || 'badge'}">
      <defs>
        <clipPath id="${clipId}"><path d="${sh.inner}"/></clipPath>
        <linearGradient id="${frameGradId}" x1="36" y1="24" x2="206" y2="220" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${mat.hi}"/>
          <stop offset="48%" stop-color="${mat.mid}"/>
          <stop offset="100%" stop-color="${mat.lo}"/>
        </linearGradient>
        <linearGradient id="${innerRimId}" x1="120" y1="28" x2="120" y2="212" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#000000" stop-opacity="0.52"/>
          <stop offset="45%" stop-color="#000000" stop-opacity="0.12"/>
          <stop offset="100%" stop-color="#FFFFFF" stop-opacity="0.22"/>
        </linearGradient>
        <linearGradient id="${plaqueGradId}" x1="120" y1="168" x2="120" y2="214" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${mat.plaque}"/>
          <stop offset="100%" stop-color="${mat.rim}"/>
        </linearGradient>
        ${scene.defs || ''}
      </defs>
      <path d="${sh.outer}" fill="${mat.rim}" stroke="${mat.rim}" stroke-width="5" stroke-linejoin="round"/>
      <path d="${sh.outer}" fill="url(#${frameGradId})"/>
      <path d="${sh.outer}" fill="none" stroke="#FFFFFF" stroke-width="1.3" opacity="${earned ? '0.26' : '0.18'}"/>
      <path d="${sh.inner}" fill="${mat.rim}"/>
      <g clip-path="url(#${clipId})">
        ${scene.inside}
      </g>
      <path d="${sh.inner}" fill="none" stroke="url(#${innerRimId})" stroke-width="3.2"/>
      ${frameOrnaments}
      ${scene.breakout || ''}
      ${plaqueMarkup}
    </svg>`;
  }

  // =========================================================================
  // UNEARNED STATE: PRE-DAWN UNVISITED WINDOW (Round 2 slightly crisper ridge + spark)
  // =========================================================================
  function buildUnearnedScene(familyId) {
    const skyId = uid('un_sky');
    const accents = {
      dailySteps: '#3DA0FF',
      lifetimeSteps: '#5AB0FF',
      stepStreak: '#FF8C1E',
      weeksReached: '#38CCE8',
      workouts: '#FF7847',
      trainingWeeks: '#FFA733',
      trainingHours: '#FFC44D',
      distance: '#F09436',
      sports: '#FF9F2E',
      weightLifted: '#FF6A1A',
      strengthRecords: '#E8803A',
      goodNights: '#FFD470',
      nightStreak: '#B49CFF',
      highRecovery: '#3CE068',
      daysWorn: '#4AB3FF'
    };
    const spark = accents[familyId] || '#5AB0FF';

    let contour = '';
    let beacon = '';
    switch (familyId) {
      case 'dailySteps':
        contour = `
          <path d="M 30 176 L 86 112 L 128 144 L 166 102 L 214 176 L 214 218 L 30 218 Z" fill="#2A3244"/>
          <path d="M 30 194 L 98 132 L 148 166 L 214 138 L 214 218 L 30 218 Z" fill="#1D2330"/>
          <path d="M 100 184 Q 124 166 114 150 Q 108 138 122 130" fill="none" stroke="#485470" stroke-width="3.2" stroke-linecap="round"/>`;
        beacon = `<circle cx="122" cy="126" r="4.2" fill="${spark}"/>`;
        break;
      case 'lifetimeSteps':
        contour = `
          <path d="M 22 138 Q 72 110 118 128 Q 164 104 218 134 L 218 214 L 22 214 Z" fill="#293245"/>
          <path d="M 22 154 Q 82 130 146 148 Q 182 136 218 148 L 218 214 L 22 214 Z" fill="#1D2434"/>
          <path d="M 104 176 C 136 164 142 154 118 146 C 98 140 102 131 124 125 C 108 132 108 139 124 145 C 152 154 150 166 122 178 Z" fill="#465470"/>`;
        beacon = `<circle cx="126" cy="122" r="4.4" fill="${spark}"/>`;
        break;
      case 'stepStreak':
        contour = `
          <path d="M 34 176 L 68 134 L 96 176 Z M 146 176 L 176 130 L 208 176 Z" fill="#273042"/>
          <path d="M 94 166 L 146 154 L 148 162 L 96 174 Z" fill="#353E52"/>
          <path d="M 96 154 L 148 166 L 146 174 L 94 162 Z" fill="#2C3445"/>`;
        beacon = `<path d="M 120 130 Q 130 144 120 158 Q 110 144 120 130 Z" fill="${spark}"/>`;
        break;
      case 'weeksReached':
        contour = `
          <path d="M 34 142 C 76 114 118 116 150 138 C 176 154 196 142 214 132 L 214 218 L 34 218 Z" fill="#283142"/>
          <path d="M 34 166 C 84 144 146 148 214 166 L 214 218 L 34 218 Z" fill="#1C2230"/>`;
        beacon = `<circle cx="164" cy="110" r="4.2" fill="${spark}"/>`;
        break;
      case 'workouts':
        contour = `
          <path d="M 48 92 L 96 98 L 106 178 L 48 178 Z M 192 92 L 144 98 L 134 178 L 192 178 Z" fill="#2A3142"/>
          <path d="M 48 164 L 192 164 L 192 214 L 48 214 Z" fill="#1C212E"/>`;
        beacon = `<circle cx="120" cy="122" r="4.8" fill="${spark}"/>`;
        break;
      case 'trainingWeeks':
        contour = `
          <path d="M 38 128 L 202 128 L 202 174 L 178 174 L 178 150 A 14 14 0 0 0 150 150 L 150 174 L 134 174 L 134 150 A 14 14 0 0 0 106 150 L 106 174 L 90 174 L 90 150 A 14 14 0 0 0 62 150 L 62 174 L 38 174 Z" fill="#2A3142"/>`;
        beacon = `<circle cx="120" cy="106" r="4.4" fill="${spark}"/>`;
        break;
      case 'trainingHours':
        contour = `
          <path d="M 56 138 A 64 64 0 0 1 184 138" fill="none" stroke="#3D465C" stroke-width="2.2" stroke-dasharray="5 6"/>
          <path d="M 32 134 Q 120 124 208 134 L 208 210 L 32 210 Z" fill="#232938"/>
          <path d="M 32 150 Q 120 142 208 150 L 208 210 L 32 210 Z" fill="#181D29"/>
          <path d="M 76 155 L 90 155 L 90 140 L 104 140 L 104 124 L 118 124 L 118 106 L 130 106 L 130 88 L 135 88 L 135 155 Z" fill="#2F374C"/>
          <polygon points="135,88 150,155 135,155" fill="#1E2434"/>`;
        beacon = `<circle cx="132" cy="83" r="4.8" fill="${spark}"/>`;
        break;
      case 'distance':
        contour = `
          <path d="M 28 132 Q 120 118 212 132 L 212 214 L 28 214 Z" fill="#272F40"/>
          <path d="M 88 206 L 116 128 L 124 128 L 152 206 Z" fill="#1B202C"/>`;
        beacon = `<circle cx="120" cy="120" r="4.2" fill="${spark}"/>`;
        break;
      case 'sports':
        contour = `
          <path d="M 52 146 L 96 104 L 144 146 L 194 112 L 194 214 L 52 214 Z" fill="#283042"/>
          <path d="M 52 162 Q 120 144 194 164 L 194 214 L 52 214 Z" fill="#1C2230"/>`;
        beacon = `<circle cx="120" cy="84" r="4.4" fill="${spark}"/>`;
        break;
      case 'weightLifted':
        contour = `
          <path d="M 38 148 L 76 148 L 80 112 A 40 36 0 0 1 160 112 L 164 148 L 204 148 L 204 212 L 38 212 Z" fill="#292D3B"/>
          <path d="M 86 148 L 150 148 L 144 158 L 132 158 L 136 170 L 104 170 L 108 158 L 96 158 Z" fill="#1A1D26"/>`;
        beacon = `<circle cx="120" cy="126" r="5.4" fill="${spark}"/>`;
        break;
      case 'strengthRecords':
        contour = `
          <polygon points="120,64 156,174 84,174" fill="#2B3242"/>
          <polygon points="120,64 156,174 120,174" fill="#1F2433"/>`;
        beacon = `<polygon points="120,54 124,61 120,68 116,61" fill="${spark}"/>`;
        break;
      case 'goodNights':
        contour = `
          <path d="M 42 136 Q 86 104 124 132 Q 162 110 202 136 L 202 152 L 42 152 Z" fill="#282E44"/>
          <rect x="42" y="150" width="160" height="64" fill="#1B1F30"/>
          <path d="M 146 72 A 15 15 0 1 0 164 90 A 11.5 11.5 0 1 1 146 72 Z" fill="#464E6B"/>`;
        beacon = `
          <rect x="91" y="131" width="6.2" height="7" rx="1" fill="${spark}"/>
          <rect x="91" y="156" width="6.2" height="2.6" rx="1" fill="${spark}" opacity="0.5"/>`;
        break;
      case 'nightStreak':
        contour = `
          <path d="M 52 178 L 76 124 L 98 178 L 120 110 L 142 178 L 166 128 L 190 178 L 190 214 L 52 214 Z" fill="#272C40"/>`;
        beacon = `<circle cx="120" cy="82" r="4.4" fill="${spark}"/>`;
        break;
      case 'highRecovery':
        contour = `
          <path d="M 44 146 Q 90 120 126 146 L 126 212 L 44 212 Z" fill="#233233"/>
          <path d="M 196 138 Q 148 122 110 156 L 110 212 L 196 212 Z" fill="#1B2629"/>
          <path d="M 122 114 Q 108 134 128 156 Q 134 166 116 176" fill="none" stroke="#364C4C" stroke-width="5" stroke-linecap="round"/>`;
        beacon = `<circle cx="122" cy="112" r="4.8" fill="${spark}"/>`;
        break;
      case 'daysWorn':
      default:
        contour = `
          <rect x="44" y="150" width="152" height="64" fill="#1C2334"/>
          <path d="M 86 152 L 108 132 L 134 132 L 156 152 Z" fill="#293245"/>
          <polygon points="112,136 128,136 124,92 116,92" fill="#354057"/>`;
        beacon = `<circle cx="120" cy="89" r="5.6" fill="${spark}"/>`;
        break;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="32" x2="120" y2="196" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#1C212E"/>
        <stop offset="65%" stop-color="#161B26"/>
        <stop offset="100%" stop-color="#11151E"/>
      </linearGradient>`,
      inside: `
        <rect x="16" y="16" width="208" height="208" fill="url(#${skyId})"/>
        <circle cx="82" cy="74" r="1.5" fill="#5D6782" opacity="0.55"/>
        <circle cx="164" cy="66" r="1.5" fill="#5D6782" opacity="0.5"/>
        ${contour}
        ${beacon}`,
      breakout: ''
    };
  }

  // =========================================================================
  // 16 FAMILY LANDSCAPE BUILDERS — ROUND 2 REDRAWS & CRAFT UPGRADES
  // =========================================================================

  // 1. dailySteps — The Mountain Switchback (Roman Arch, clean sun/peak separation!)
  function sceneDailySteps(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('ds_sky');

    const skies = [
      ['#153057', '#2D6BB0', '#7AB4E8'],
      ['#0F4080', '#1C7BE0', '#8ED0FF'],
      ['#0B4CA6', '#1688FA', '#B8E5FF'],
      ['#133B88', '#3B82E6', '#FFD094'],
      ['#152154', '#5A5FD6', '#FFA06B']
    ][st];

    // Place golden sun clearly on upper-left sky so it NEVER collides with snow peak on right!
    const sunX = 82;
    const sunY = Math.round(lerp(100, 68, t));
    const sunR = Math.round(lerp(15, 22, t));
    // Main peak slightly right-of-center for dynamic WPA poster balance
    const pkX = 132;
    const pkY = st >= 3 ? 46 : Math.round(lerp(82, 58, t));

    const pathD = st <= 1
      ? 'M 102 180 C 136 168 136 154 114 143 C 96 134 108 122 128 112'
      : 'M 94 182 C 148 168 148 154 114 142 C 88 132 98 118 130 106 C 144 100 138 90 128 84';

    let breakout = '';
    if (st >= 3) {
      // Seamless peak extension curving cleanly into the Roman arch with crisp contour for light & dark
      const tipY = st === 4 ? 10 : 18;
      breakout = `
        <g>
          <path d="M 132 ${tipY} L 158 55 Q 132 42 106 52 Z" fill="#1F72E0" stroke="#0A1A36" stroke-width="2" stroke-linejoin="round"/>
          <path d="M 132 ${tipY} L 158 55 Q 144 47 132 46 Z" fill="#0B2245"/>
          <polygon points="132,${tipY + 1} 146,38 138,34 132,41 125,34 118,38" fill="#EEF6FF"/>
          <polygon points="132,${tipY + 1} 146,38 138,34 132,41" fill="#BDD9F7"/>
          ${st === 4 ? `<path d="M 164 64 Q 192 56 218 64 Q 194 71 166 70 Z" fill="#FFF1D6" stroke="#183563" stroke-width="1.2" opacity="0.94"/>` : ''}
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="178" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="56%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="44" y="34" width="152" height="180" fill="url(#${skyId})"/>
        <circle cx="${sunX}" cy="${sunY}" r="${sunR}" fill="${st >= 2 ? '#FFD678' : '#FFF4D6'}"/>
        ${st >= 2 ? `<path d="M 52 94 Q 78 88 104 94 Q 82 99 52 99 Z" fill="#FFFFFF" opacity="0.32"/>` : ''}
        <!-- Distant left mountain shoulder -->
        <polygon points="44,168 82,102 128,158 128,214 44,214" fill="#1A54A8"/>
        <polygon points="82,102 128,158 88,158" fill="#0F3570"/>
        <!-- Main alpine massif (split sunlit vs cobalt shadow) -->
        <polygon points="48,196 ${pkX},${pkY} 198,196 198,214 48,214" fill="#1F72E0"/>
        <polygon points="${pkX},${pkY} 198,196 ${pkX},196" fill="#0B2245"/>
        <!-- Chiseled snow cap -->
        <polygon points="${pkX},${pkY} ${pkX + 18},${pkY + 25} ${pkX + 7},${pkY + 20} ${pkX},${pkY + 28} ${pkX - 9},${pkY + 20} ${pkX - 18},${pkY + 25}" fill="#EEF6FF"/>
        <polygon points="${pkX},${pkY} ${pkX + 18},${pkY + 25} ${pkX + 7},${pkY + 20} ${pkX},${pkY + 28}" fill="#BDD9F7"/>
        <!-- Deep valley pine flank foreground -->
        <path d="M 44 156 Q 82 152 114 176 L 44 214 Z" fill="#081C38"/>
        <!-- Winding cream trail switchback -->
        <path d="${pathD}" fill="none" stroke="#FFF6E6" stroke-width="${st >= 3 ? 6.5 : 5.5}" stroke-linecap="round"/>
        <path d="${pathD}" fill="none" stroke="#FFBC66" stroke-width="1.8" stroke-linecap="round" opacity="${st >= 2 ? 0.72 : 0}"/>`,
      breakout
    };
  }

  // 2. lifetimeSteps — The Great Journey / Endless Horizon (Round 2: Pure Horizontal Elliptical Belvedere + Tapered Perspective Trail + Epic 25M Apotheosis!)
  function sceneLifetimeSteps(idx, total) {
    const lv = Math.min(7, Math.max(0, idx));
    const skyId = uid('ls_sky');
    const aurId = uid('ls_aur');
    const aur2Id = uid('ls_aur2');
    const trailId = uid('ls_tr');

    // 8 unmistakable expedition atmospheres (clear at 60 px without reading the number!)
    const skyStops = [
      ['#1B3B6E', '#4888CF', '#AEDFFB'], // 0: 100K — Pale morning mist foothill
      ['#0A4DA8', '#1F98FF', '#CCF4FF'], // 1: 250K — Vivid azure river valley
      ['#083682', '#1674E0', '#C4F0FF'], // 2: 500K — Royal blue alpine snow range
      ['#102F78', '#2F79DB', '#FFD784'], // 3: 1M   — Golden afternoon overlook
      ['#1B1D5E', '#7E45A6', '#FF824F'], // 4: 2.5M — Coral-violet sunset cloud sea
      ['#08133A', '#163D8A', '#42BAE8'], // 5: 5M   — Midnight sapphire moonlit pass
      ['#050E2E', '#0D2C6E', '#1F80B8'], // 6: 10M  — Polar emerald aurora ridge
      ['#081442', '#1D5CD4', '#FFE799']  // 7: 25M  — Roof of the World (golden sunrise meets cosmic aurora!)
    ][lv];

    let skyDetails = '';
    let farRange = '';
    let midTerrain = '';
    let foreTerrain = '';
    let trailSvg = '';
    let breakout = '';

    if (lv === 0) {
      // 100K: Quiet wide dawn sky, pale morning sun far-left, two soft rolling hills, short broad tapered path climbing over the first hill
      skyDetails = `
        <circle cx="64" cy="102" r="13" fill="#FFF5D4"/>
        <path d="M 134 92 Q 160 84 188 92 Q 164 97 134 96 Z" fill="#DCF2FF" opacity="0.46"/>`;
      farRange = `<path d="M 22 138 Q 76 116 130 132 Q 174 118 218 134 L 218 184 L 22 184 Z" fill="#2B67B2"/>`;
      midTerrain = `<path d="M 22 152 Q 80 134 142 150 Q 180 142 218 152 L 218 208 L 22 208 Z" fill="#184382"/>`;
      foreTerrain = `<path d="M 22 166 Q 82 154 128 170 L 22 208 Z M 218 164 Q 166 156 132 172 L 218 208 Z" fill="#0B224A"/>`;
      // True tapered perspective trail (broad at foreground, tapering cleanly over the first crest!)
      trailSvg = `
        <path d="M 102 178 C 118 166 122 156 116 146 C 113 141 116 137 122 134 C 120 138 121 142 126 146 C 136 156 136 168 126 178 Z" fill="#FFF3D9"/>
        <path d="M 114 176 C 125 164 126 155 120 146" fill="none" stroke="#FFD082" stroke-width="1.8" stroke-linecap="round" opacity="0.7"/>`;
    } else if (lv === 1) {
      // 250K: Vivid cerulean day, cloud, gleaming turquoise valley river + crisp stone arched footbridge, tapered 2-bend path crossing river!
      skyDetails = `
        <circle cx="82" cy="90" r="15" fill="#FFE89C"/>
        <path d="M 130 86 Q 158 76 188 86 Q 162 92 130 91 Z" fill="#FFFFFF" opacity="0.65"/>`;
      farRange = `<path d="M 22 128 Q 68 104 114 122 Q 164 98 218 124 L 218 176 L 22 176 Z" fill="#1C6BC9"/>`;
      midTerrain = `
        <path d="M 22 140 Q 74 120 128 138 Q 174 124 218 138 L 218 208 L 22 208 Z" fill="#134C96"/>
        <!-- Bright turquoise meandering valley river spanning the oval -->
        <path d="M 22 156 C 72 142 116 146 156 152 C 182 156 200 150 218 146 L 218 166 C 194 168 168 166 134 160 C 94 154 56 160 22 172 Z" fill="#32D6ED"/>
        <path d="M 42 157 Q 86 149 112 152 M 142 154 Q 174 158 202 152" fill="none" stroke="#CCFBFF" stroke-width="2" stroke-linecap="round" opacity="0.82"/>`;
      foreTerrain = `<path d="M 22 162 Q 74 152 104 176 L 22 208 Z M 218 160 Q 172 154 144 176 L 218 208 Z" fill="#0A254F"/>`;
      trailSvg = `
        <!-- Far path continuing past the river into the distant hills -->
        <path d="M 118 145 C 102 138 102 130 122 124 C 136 120 144 116 148 113 C 144 118 138 122 126 127 C 110 133 111 138 127 145 Z" fill="#FFF4DC"/>
        <!-- Crisp arched stone footbridge crossing the turquoise river -->
        <path d="M 103 156 Q 123 141 143 156 L 138 161 Q 123 150 108 161 Z" fill="#132E5C"/>
        <path d="M 106 154 Q 123 142 140 154" fill="none" stroke="#FFF4DC" stroke-width="3.6" stroke-linecap="round"/>
        <!-- Broad foreground trail flowing straight onto the bridge arch -->
        <path d="M 102 178 C 114 168 117 159 118 148 L 128 148 C 131 160 133 169 126 178 Z" fill="#FFF4DC"/>`;
    } else if (lv === 2) {
      // 500K: Royal blue high-country sky, sun upper-right, wide 3-peak snowy panoramic mountain range, pine flanks, tapered 3-bend trail climbing to pass!
      skyDetails = `
        <circle cx="164" cy="86" r="16" fill="#FFE694"/>
        <path d="M 42 90 Q 76 82 110 90 Q 78 96 42 95 Z" fill="#E8F8FF" opacity="0.48"/>`;
      farRange = `
        <polygon points="22,136 62,90 96,122 132,82 168,120 196,94 218,132 218,176 22,176" fill="#1C6AD4"/>
        <polygon points="62,90 96,122 66,122" fill="#0E3E8A"/>
        <polygon points="132,82 168,120 134,120" fill="#0E3E8A"/>
        <polygon points="196,94 218,132 196,132" fill="#0E3E8A"/>
        <polygon points="62,90 74,104 66,101 62,107 56,101 49,104" fill="#F2F9FF"/>
        <polygon points="132,82 146,100 137,96 132,103 125,96 117,100" fill="#F5FAFF"/>
        <polygon points="196,94 205,107 196,104 187,107" fill="#E8F4FF"/>`;
      midTerrain = `<path d="M 22 140 Q 70 120 112 136 Q 158 122 218 138 L 218 208 L 22 208 Z" fill="#114082"/>`;
      foreTerrain = `
        <path d="M 22 152 Q 68 142 98 176 L 22 208 Z M 218 150 Q 170 140 144 176 L 218 208 Z" fill="#081E40"/>
        <polygon points="48,136 56,156 40,156" fill="#081E40"/>
        <polygon points="60,142 67,160 53,160" fill="#0B2854"/>
        <polygon points="188,136 196,156 180,156" fill="#081E40"/>`;
      // True tapered 3-bend alpine trail narrowing smoothly into the distant pass!
      trailSvg = `
        <path d="M 98 178 C 142 168 144 156 112 146 C 84 138 88 128 106 122 C 114 119 112 115 104 112 C 115 114 120 119 112 124 C 98 130 96 136 122 143 C 158 154 158 168 124 178 Z" fill="#FFF6E2"/>`;
    } else if (lv === 3) {
      // 1M: Golden afternoon overlook! Warm apricot-gold horizon, big centered sun over the saddle, FIRST snowy twin peaks breaking cleanly out of the elliptical crown!
      skyDetails = `
        <circle cx="120" cy="100" r="24" fill="#FFE082"/>
        <circle cx="120" cy="100" r="16" fill="#FFF7D6"/>`;
      farRange = `
        <polygon points="22,136 60,88 104,120 120,110 136,120 178,86 218,134 218,176 22,176" fill="#1E62C4"/>
        <polygon points="60,88 104,120 64,120" fill="#0E3473"/>
        <polygon points="178,86 218,134 178,134" fill="#0E3473"/>
        <polygon points="60,88 73,104 63,100 52,104" fill="#FFF1D6"/>
        <polygon points="178,86 190,102 180,98 168,102" fill="#FFF1D6"/>`;
      midTerrain = `
        <path d="M 22 140 Q 76 118 114 136 L 126 136 Q 166 116 218 140 L 218 208 L 22 208 Z" fill="#143D7A"/>
        <path d="M 22 154 Q 82 140 118 150 Q 162 138 218 154 L 218 208 L 22 208 Z" fill="#0C2754"/>`;
      foreTerrain = `<path d="M 22 158 Q 68 150 96 178 L 22 208 Z M 218 158 Q 172 150 144 178 L 218 208 Z" fill="#071836"/>`;
      trailSvg = `
        <path d="M 98 178 C 146 168 148 154 114 144 C 86 136 92 126 118 120 C 125 118 124 114 120 111 C 127 114 129 119 122 122 C 102 128 98 134 124 141 C 162 152 162 166 124 178 Z" fill="#FFE699"/>
        <path d="M 108 177 C 148 166 150 154 118 144" fill="none" stroke="#FFF9E6" stroke-width="2" stroke-linecap="round"/>`;
      breakout = `
        <g>
          <!-- First sculpted twin alpine crest crowning the wide oval brow cleanly -->
          <path d="M 74 53 L 104 24 L 122 39 L 142 28 L 166 53 Q 120 45 74 53 Z" fill="#1D66CC" stroke="#08142B" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 104 24 L 122 39 L 106 48 Z M 142 28 L 166 53 L 142 48 Z" fill="#0D2C61"/>
          <polygon points="104,25 114,36 106,33 100,38 94,35" fill="#FFF2D6"/>
          <polygon points="142,29 151,39 144,36 138,40 134,38" fill="#FFF2D6"/>
        </g>`;
    } else if (lv === 4) {
      // 2.5M: Dramatic plum-coral sunset + LUMINOUS SEA OF CLOUDS across middle valley + coral alpenglow crest (NO awkward floating surfboard stick!)
      skyDetails = `
        <circle cx="72" cy="94" r="22" fill="#FFBE6B"/>
        <circle cx="72" cy="94" r="14" fill="#FFF1C2"/>`;
      farRange = `
        <polygon points="22,128 58,90 92,120 136,80 178,122 202,94 218,128 218,154 22,154" fill="#524299"/>
        <polygon points="136,80 178,122 136,122" fill="#271F5C"/>
        <polygon points="136,80 150,98 140,94 136,101 128,94 120,98" fill="#FFE2CE"/>
        <polygon points="58,90 68,103 58,100 49,103" fill="#FFE2CE"/>`;
      midTerrain = `
        <!-- Luminous cream-and-peach SEA OF CLOUDS sweeping across the entire middle panorama! -->
        <path d="M 22 130 Q 52 118 82 126 Q 112 116 144 126 Q 178 116 218 128 L 218 148 L 22 148 Z" fill="#FFE6D0"/>
        <path d="M 22 138 Q 68 128 116 138 Q 166 128 218 138 L 218 154 L 22 154 Z" fill="#F5A68A"/>
        <path d="M 22 148 Q 82 138 144 150 Q 182 142 218 150 L 218 208 L 22 208 Z" fill="#261E54"/>`;
      foreTerrain = `<path d="M 22 154 Q 74 146 102 178 L 22 208 Z M 218 154 Q 168 144 140 178 L 218 208 Z" fill="#130E30"/>`;
      trailSvg = `
        <path d="M 98 178 C 144 168 146 156 114 148 C 90 142 98 134 132 128 C 106 135 102 140 124 146 C 160 156 158 168 124 178 Z" fill="#FFCE8A"/>
        <path d="M 108 177 C 144 167 148 157 118 148" fill="none" stroke="#FFF4DC" stroke-width="1.8" stroke-linecap="round"/>`;
      breakout = `
        <g>
          <!-- Sweeping coral-sunset mountain range + integrated cloud-mist apron hugging the oval top! -->
          <path d="M 60 56 L 94 26 L 112 37 L 136 16 L 178 55 Q 120 44 60 56 Z" fill="#5D48A8" stroke="#181236" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 136 16 L 178 55 L 136 47 Z M 94 26 L 112 37 L 94 49 Z" fill="#241C54"/>
          <polygon points="136,17 151,34 142,30 136,37 128,30 121,34" fill="#FFE8D6"/>
          <polygon points="94,27 104,38 94,35 85,39" fill="#FFD6BE"/>
          <path d="M 62 56 Q 94 44 126 50 Q 156 42 184 56 Q 152 52 120 51 Q 88 52 62 56 Z" fill="#FFE6D0" stroke="#241C54" stroke-width="1.2" opacity="0.95"/>
        </g>`;
    } else if (lv === 5) {
      // 5M: Deep midnight sapphire + crisp silver CRESCENT MOON + tapered glowing cyan glacier trail + proud 3-peak silver massif crown!
      skyDetails = `
        <circle cx="58" cy="84" r="1.6" fill="#E8F6FF" opacity="0.88"/>
        <circle cx="96" cy="76" r="1.3" fill="#B8E4FF" opacity="0.8"/>
        <circle cx="136" cy="80" r="1.5" fill="#FFF3CC" opacity="0.85"/>
        <circle cx="188" cy="102" r="1.4" fill="#E8F6FF" opacity="0.75"/>
        <path d="M 168 74 A 14 14 0 1 0 185 92 A 10.5 10.5 0 1 1 168 74 Z" fill="#FFF4D4"/>`;
      farRange = `
        <polygon points="22,136 58,88 92,122 124,84 158,122 190,92 218,132 218,176 22,176" fill="#184C9E"/>
        <polygon points="58,88 92,122 58,122" fill="#0A2152"/>
        <polygon points="124,84 158,122 124,122" fill="#0A2152"/>
        <polygon points="190,92 218,132 190,132" fill="#0A2152"/>
        <polygon points="58,88 69,102 58,99 48,102" fill="#E0F4FF"/>
        <polygon points="124,84 137,100 124,96 112,100" fill="#EBF8FF"/>
        <polygon points="190,92 200,104 190,101 180,104" fill="#D4EEFF"/>`;
      midTerrain = `
        <path d="M 22 142 Q 76 122 120 138 Q 166 122 218 140 L 218 208 L 22 208 Z" fill="#0F306B"/>
        <path d="M 22 154 Q 86 140 144 152 Q 182 144 218 152 L 218 208 L 22 208 Z" fill="#091D45"/>`;
      foreTerrain = `<path d="M 22 158 Q 68 150 94 178 L 22 208 Z M 218 158 Q 172 150 146 178 L 218 208 Z" fill="#06122E"/>`;
      trailSvg = `
        <path d="M 96 178 C 146 168 148 154 114 144 C 82 136 88 126 124 120 C 138 117 134 112 122 108 C 139 112 144 118 128 122 C 98 128 94 134 124 142 C 162 152 162 166 124 178 Z" fill="#66DCFF"/>
        <path d="M 106 177 C 148 166 150 154 118 144" fill="none" stroke="#EBFAFF" stroke-width="1.8" stroke-linecap="round"/>`;
      breakout = `
        <g>
          <path d="M 54 57 L 86 28 L 102 40 L 122 15 L 144 40 L 160 26 L 188 57 Q 120 44 54 57 Z" fill="#1C5CC2" stroke="#061029" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 122 15 L 144 40 L 122 47 Z M 86 28 L 102 40 L 86 50 Z M 160 26 L 188 57 L 160 50 Z" fill="#091D47"/>
          <polygon points="122,16 135,33 127,29 122,36 116,29 109,33" fill="#F2FAFF"/>
          <polygon points="86,29 94,39 86,36 78,40" fill="#D8F0FF"/>
          <polygon points="160,27 169,38 160,35 152,39" fill="#D8F0FF"/>
          <path d="M 176 12 L 177.8 16.2 L 182 18 L 177.8 19.8 L 176 24 L 174.2 19.8 L 170 18 L 174.2 16.2 Z" fill="#FFF3C2" stroke="#0B193D" stroke-width="0.9"/>
        </g>`;
    } else if (lv === 6) {
      // 10M: Polar night + VIVID EMERALD-MINT AURORA curtains sweeping sky & arching cleanly over peaks + glowing amber expedition trail!
      skyDetails = `
        <path d="M 24 92 C 66 66 106 92 146 72 C 174 60 196 70 216 84 L 216 102 C 192 90 172 80 146 92 C 106 110 66 88 24 110 Z" fill="url(#${aurId})" opacity="0.86"/>
        <circle cx="56" cy="76" r="1.7" fill="#ECFFF8" opacity="0.9"/>
        <circle cx="182" cy="78" r="1.6" fill="#FFEAA3" opacity="0.9"/>`;
      farRange = `
        <polygon points="22,136 62,88 98,122 134,84 172,122 198,94 218,132 218,176 22,176" fill="#134C8A"/>
        <polygon points="62,88 98,122 62,122" fill="#08214A"/>
        <polygon points="134,84 172,122 134,122" fill="#08214A"/>
        <polygon points="62,88 74,103 62,99 50,103" fill="#C4FFF0"/>
        <polygon points="134,84 148,102 134,97 120,102" fill="#D4FFF4"/>
        <polygon points="198,94 208,106 198,103 188,106" fill="#A6F5E4"/>`;
      midTerrain = `
        <path d="M 22 140 Q 76 120 122 138 Q 168 120 218 140 L 218 208 L 22 208 Z" fill="#0C3566"/>
        <path d="M 22 154 Q 88 140 144 154 Q 180 146 218 154 L 218 208 L 22 208 Z" fill="#071E42"/>`;
      foreTerrain = `<path d="M 22 158 Q 68 148 96 178 L 22 208 Z M 218 158 Q 172 148 144 178 L 218 208 Z" fill="#05122B"/>`;
      trailSvg = `
        <path d="M 96 178 C 148 166 148 154 114 144 C 80 136 88 124 122 118 C 136 115 130 109 118 106 C 136 109 142 116 126 120 C 96 126 92 134 124 141 C 164 152 162 166 124 178 Z" fill="#FFBC47"/>
        <path d="M 106 177 C 148 166 150 154 118 144" fill="none" stroke="#FFF4C4" stroke-width="1.8" stroke-linecap="round"/>
        <circle cx="118" cy="105" r="3" fill="#FFF2B2"/>`;
      breakout = `
        <g>
          <path d="M 38 64 C 68 22 98 18 126 26 C 154 34 180 22 204 62 C 180 38 154 44 124 38 C 94 32 66 40 38 64 Z" fill="url(#${aurId})" stroke="#061430" stroke-width="1.5" stroke-linejoin="round"/>
          <path d="M 52 57 L 84 26 L 100 39 L 120 13 L 142 39 L 158 25 L 190 57 Q 120 44 52 57 Z" fill="#1458A8" stroke="#061029" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 120 13 L 142 39 L 120 46 Z M 84 26 L 100 39 L 84 50 Z M 158 25 L 190 57 L 158 50 Z" fill="#071E4A"/>
          <polygon points="120,14 134,32 125,28 120,36 114,28 106,32" fill="#DCFFF5"/>
          <polygon points="84,27 93,38 84,35 75,39" fill="#B8F7E8"/>
          <polygon points="158,26 167,37 158,34 149,38" fill="#B8F7E8"/>
          <path d="M 58 16 L 60 21 L 65 23 L 60 25 L 58 30 L 56 25 L 51 23 L 56 21 Z" fill="#B8FFF0" stroke="#061430" stroke-width="0.9"/>
          <path d="M 184 16 L 185.8 20.2 L 190 22 L 185.8 23.8 L 184 28 L 182.2 23.8 L 178 22 L 182.2 20.2 Z" fill="#FFE699" stroke="#061430" stroke-width="0.9"/>
        </g>`;
    } else {
      // 7: 25M — THE ROOF OF THE WORLD (THE MOST MAGNIFICENT BADGE OF ALL!)
      // Luminous golden sunrise-over-continents meeting cosmic indigo + sweeping multi-color aurora canopy +
      // radiant stepped sunburst fan + towering gilded 3-peak Himalayan crown + endless 5-bend golden trail + zenith North Star!
      skyDetails = `
        <!-- Radiant golden sunrise vault rising behind the ends of the earth! -->
        <circle cx="120" cy="122" r="56" fill="#FFBD4A" opacity="0.34"/>
        <circle cx="120" cy="122" r="36" fill="#FFE082" opacity="0.82"/>
        <circle cx="120" cy="122" r="22" fill="#FFFDF0"/>
        <!-- Sculpted sunlit rays fanning upward into the cosmic sapphire zenith -->
        <polygon points="120,122 52,66 76,60" fill="#FFF5CC" opacity="0.22"/>
        <polygon points="120,122 164,60 188,66" fill="#FFF5CC" opacity="0.22"/>
        <polygon points="120,122 104,54 136,54" fill="#FFF9E0" opacity="0.26"/>
        <circle cx="48" cy="82" r="1.7" fill="#FFF6D6"/>
        <circle cx="192" cy="82" r="1.7" fill="#D4FFF4"/>`;
      farRange = `
        <!-- Epic recessed continental amphitheater framing the blinding golden infinity pass -->
        <polygon points="22,136 54,84 94,120 112,114 128,114 146,120 186,84 218,136 218,168 22,168" fill="#1B55B5"/>
        <polygon points="54,84 94,120 54,120" fill="#0B2252"/>
        <polygon points="186,84 218,136 186,136" fill="#0B2252"/>
        <polygon points="54,84 70,104 59,99 54,106 46,99 38,104" fill="#FFF4D6"/>
        <polygon points="186,84 200,104 191,99 186,106 178,99 170,104" fill="#FFF4D6"/>`;
      midTerrain = `
        <!-- Glowing golden-mint mist belt cradling the endless valleys -->
        <path d="M 22 132 Q 62 122 100 130 Q 120 126 140 130 Q 178 122 218 132 L 218 146 L 22 146 Z" fill="#FFF0C8" opacity="0.65"/>
        <path d="M 22 142 Q 76 126 120 140 Q 166 126 218 142 L 218 208 L 22 208 Z" fill="#103470"/>
        <path d="M 22 156 Q 86 142 144 154 Q 182 146 218 156 L 218 208 L 22 208 Z" fill="#081C42"/>`;
      foreTerrain = `
        <path d="M 22 158 Q 64 148 92 178 L 22 208 Z M 218 158 Q 176 148 148 178 L 218 208 Z" fill="#051029"/>
        <polygon points="44,142 52,162 36,162" fill="#051029"/>
        <polygon points="196,142 204,162 188,162" fill="#051029"/>`;
      trailSvg = `
        <!-- Endless tapered golden expedition road winding 5 bends straight into the sunlit roof of the world! -->
        <path d="M 92 178 C 148 168 150 156 112 146 C 78 138 86 128 124 122 C 138 119 132 115 120 113 C 137 115 144 120 128 124 C 98 130 92 136 124 143 C 166 154 166 168 126 178 Z" fill="url(#${trailId})"/>
        <path d="M 104 177 C 150 166 152 155 116 145 C 88 137 94 129 124 123" fill="none" stroke="#FFFDF2" stroke-width="2" stroke-linecap="round"/>`;
      breakout = `
        <g>
          <!-- Sweeping gilded-aurora celestial canopy arching organically along the elliptical brow -->
          <path d="M 26 72 C 56 20 94 12 120 19 C 146 26 184 14 214 72 C 186 38 152 42 120 36 C 88 30 54 40 26 72 Z" fill="url(#${aur2Id})" stroke="#081430" stroke-width="1.6" stroke-linejoin="round"/>
          <!-- Radiant sculpted golden sunrise-halo & stepped sun-rays behind the 3-peak crown! -->
          <path d="M 74 52 A 46 46 0 0 1 166 52 Z" fill="#FFC94D" stroke="#0B183B" stroke-width="1.6"/>
          <path d="M 88 52 A 32 32 0 0 1 152 52 Z" fill="#FFF8D8"/>
          <polygon points="120,46 60,22 72,18" fill="#FFE082" stroke="#0B183B" stroke-width="1"/>
          <polygon points="120,46 180,22 168,18" fill="#FFE082" stroke="#0B183B" stroke-width="1"/>
          <!-- Grand 3-peak Roof-of-the-World gilded summit crown (peak tip cleanly below zenith North Star!) -->
          <path d="M 44 62 L 80 28 L 98 42 L 120 16 L 142 42 L 160 28 L 196 62 Q 120 43 44 62 Z" fill="#1D64CC" stroke="#061029" stroke-width="2" stroke-linejoin="round"/>
          <path d="M 120 16 L 142 42 L 120 48 Z M 80 28 L 98 42 L 80 54 Z M 160 28 L 196 62 L 160 54 Z" fill="#091D4A"/>
          <polygon points="120,17 134,34 126,30 120,38 113,30 106,34" fill="#FFFDF2"/>
          <polygon points="120,17 134,34 126,30 120,38" fill="#FFD980"/>
          <polygon points="80,29 91,41 80,37 71,42" fill="#FFF6D6"/>
          <polygon points="160,29 170,41 160,37 150,42" fill="#FFF6D6"/>
          <!-- Crowning North Star compass diamond cleanly hovering above the summit + flanking jewel glints -->
          <path d="M 120 0 L 122.6 5.4 L 128.4 7.6 L 122.6 9.8 L 120 15.2 L 117.4 9.8 L 111.6 7.6 L 117.4 5.4 Z" fill="#FFF8CC" stroke="#0A183B" stroke-width="1.1" stroke-linejoin="round"/>
          <path d="M 44 26 L 46.2 31.2 L 51.4 33.4 L 46.2 35.6 L 44 40.8 L 41.8 35.6 L 36.6 33.4 L 41.8 31.2 Z" fill="#9EFFF0" stroke="#0A183B" stroke-width="0.9"/>
          <path d="M 196 26 L 198.2 31.2 L 203.4 33.4 L 198.2 35.6 L 196 40.8 L 193.8 35.6 L 188.6 33.4 L 193.8 31.2 Z" fill="#FFE082" stroke="#0A183B" stroke-width="0.9"/>
        </g>`;
    }

    return {
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="54" x2="120" y2="156" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${skyStops[0]}"/>
          <stop offset="56%" stop-color="${skyStops[1]}"/>
          <stop offset="100%" stop-color="${skyStops[2]}"/>
        </linearGradient>
        <linearGradient id="${aurId}" x1="24" y1="20" x2="216" y2="74" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#3AE8C6"/>
          <stop offset="52%" stop-color="#8AFFE6"/>
          <stop offset="100%" stop-color="#9A82FF"/>
        </linearGradient>
        <linearGradient id="${aur2Id}" x1="28" y1="18" x2="212" y2="68" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#48ECCD"/>
          <stop offset="34%" stop-color="#B094FF"/>
          <stop offset="66%" stop-color="#FFE694"/>
          <stop offset="100%" stop-color="#5CF2D6"/>
        </linearGradient>
        <linearGradient id="${trailId}" x1="120" y1="112" x2="120" y2="178" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#FFFDF0"/>
          <stop offset="50%" stop-color="#FFE082"/>
          <stop offset="100%" stop-color="#FFA028"/>
        </linearGradient>`,
      inside: `
        <rect x="20" y="52" width="200" height="160" fill="url(#${skyId})"/>
        ${skyDetails}
        ${farRange}
        ${midTerrain}
        ${foreTerrain}
        ${trailSvg}`,
      breakout
    };
  }

  // 3. stepStreak — The Trail Campfire Kept Burning (A-Frame Tent)
  function sceneStepStreak(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('ss_sky');
    const flameId = uid('ss_fl');

    const skyTop = st >= 3 ? '#071124' : '#0E203D';
    const skyBot = st >= 2 ? '#2B3B6B' : '#1B3E70';
    const flameTop = Math.round(lerp(116, 62, t));
    const flameW = Math.round(lerp(22, 38, t));

    let sparks = '';
    const sparkCoords = [[104,88],[136,82],[114,68],[130,60],[98,74],[142,70]];
    for (let i = 0; i < Math.min(sparkCoords.length, st + 1); i++) {
      const [sx, sy] = sparkCoords[i];
      sparks += `<circle cx="${sx}" cy="${sy}" r="${i % 2 === 0 ? 2.4 : 1.8}" fill="#FFE08A"/>`;
    }

    let breakout = '';
    if (idx >= 4) {
      const tipY = idx >= 6 ? 6 : (idx === 5 ? 11 : 15);
      breakout = `
        <g>
          <path d="M 120 ${tipY} C 132 ${tipY + 13} 133 34 120 42 C 107 34 108 ${tipY + 13} 120 ${tipY} Z" fill="#FF661A" stroke="#24110B" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 120 ${tipY + 8} C 126 ${tipY + 17} 126 33 120 39 C 114 33 114 ${tipY + 17} 120 ${tipY + 8} Z" fill="#FFE699"/>
          <circle cx="105" cy="18" r="2.4" fill="#FFBD4A" stroke="#24110B" stroke-width="0.9"/>
          <circle cx="136" cy="14" r="2.8" fill="#FFE699" stroke="#24110B" stroke-width="0.9"/>
          ${idx >= 6 ? `<circle cx="120" cy="4" r="2.2" fill="#FFF3C4"/><circle cx="96" cy="30" r="2" fill="#FF8C2E"/><circle cx="146" cy="28" r="2" fill="#FF8C2E"/>` : ''}
        </g>`;
    }

    return {
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="40" x2="120" y2="180" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${skyTop}"/>
          <stop offset="65%" stop-color="${skyBot}"/>
          <stop offset="100%" stop-color="#4A2B2A"/>
        </linearGradient>
        <linearGradient id="${flameId}" x1="120" y1="${flameTop}" x2="120" y2="168" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#FF521B"/>
          <stop offset="55%" stop-color="#FF9F0A"/>
          <stop offset="100%" stop-color="#FFF0A8"/>
        </linearGradient>`,
      inside: `
        <rect x="30" y="34" width="180" height="180" fill="url(#${skyId})"/>
        <circle cx="120" cy="146" r="${Math.round(lerp(42, 66, t))}" fill="#FF7B1A" opacity="0.16"/>
        <circle cx="120" cy="146" r="${Math.round(lerp(28, 46, t))}" fill="#FF9F0A" opacity="0.22"/>
        ${st >= 2 ? `<path d="M 134 72 A 9 9 0 1 0 145 84 A 7 7 0 1 1 134 72 Z" fill="#DCEBFF" opacity="0.9"/>` : ''}
        <!-- Stepped pine silhouettes flanking the campfire -->
        <polygon points="44,176 70,126 88,154 78,154 96,176" fill="#0B192E"/>
        <polygon points="196,176 170,126 152,154 162,154 144,176" fill="#0B192E"/>
        <!-- Crossed firewood logs -->
        <path d="M 88 166 L 152 152 L 155 161 L 91 175 Z" fill="#4A281A"/>
        <path d="M 91 152 L 155 166 L 152 175 L 88 161 Z" fill="#633522"/>
        <!-- Sculpted multi-tongue campfire flame -->
        <path d="M 120 ${flameTop} C ${120 + flameW} ${flameTop + 34} ${120 + flameW * 0.92} 152 120 162 C ${120 - flameW * 0.92} 152 ${120 - flameW} ${flameTop + 34} 120 ${flameTop} Z" fill="url(#${flameId})"/>
        <path d="M 120 ${flameTop + 26} C ${120 + flameW * 0.56} ${flameTop + 48} ${120 + flameW * 0.52} 154 120 160 C ${120 - flameW * 0.52} 154 ${120 - flameW * 0.56} ${flameTop + 48} 120 ${flameTop + 26} Z" fill="#FFF3B8"/>
        ${sparks}`,
      breakout
    };
  }

  // 4. weeksReached — The Tidal Cove & Cresting Wave (Wave Frame)
  function sceneWeeksReached(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('wr_sky');
    const seaId = uid('wr_sea');

    const skies = [
      ['#0B3769', '#2075C7', '#8CE0F0'],
      ['#0B4A91', '#1888F0', '#AEEEF7'],
      ['#0A4F9E', '#2099FA', '#FFE2A6'],
      ['#11377A', '#2480E8', '#FFBE73'],
      ['#112763', '#2E70D6', '#FFA166']
    ][st];

    const sunY = Math.round(lerp(114, 76, t));
    let breakout = '';
    if (st >= 3) {
      breakout = `
        <g>
          <path d="M 152 44 C 178 24 214 34 224 62 C 210 52 192 54 182 66 C 174 52 162 46 152 44 Z" fill="#E8FAFF" stroke="#0C2E52" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 164 40 C 186 28 208 36 218 54 C 204 46 188 46 176 54 Z" fill="#46D6EB"/>
          ${st === 4 ? `<circle cx="222" cy="40" r="3" fill="#E8FAFF" stroke="#0C2E52" stroke-width="1"/><circle cx="204" cy="24" r="2.4" fill="#A6F2FF" stroke="#0C2E52" stroke-width="1"/>` : ''}
        </g>`;
    }

    return {
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="32" x2="120" y2="156" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${skies[0]}"/>
          <stop offset="60%" stop-color="${skies[1]}"/>
          <stop offset="100%" stop-color="${skies[2]}"/>
        </linearGradient>
        <linearGradient id="${seaId}" x1="40" y1="90" x2="196" y2="190" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#0848A3"/>
          <stop offset="55%" stop-color="#0A84FF"/>
          <stop offset="100%" stop-color="#2FC6DE"/>
        </linearGradient>`,
      inside: `
        <rect x="34" y="30" width="176" height="184" fill="url(#${skyId})"/>
        <circle cx="96" cy="${sunY}" r="${Math.round(lerp(17, 25, t))}" fill="${st >= 2 ? '#FFE18C' : '#FFF8E0'}"/>
        <!-- Warm coastal headland & distant cliff beacon -->
        <path d="M 134 146 Q 168 112 206 122 L 206 174 L 134 174 Z" fill="#D99B4E"/>
        <path d="M 154 146 Q 178 124 206 130 L 206 174 L 154 174 Z" fill="#9E622B"/>
        ${st >= 2 ? `<rect x="172" y="106" width="6" height="20" rx="1" fill="#FFF7E6"/><circle cx="175" cy="105" r="3" fill="#FFD266"/>` : ''}
        <!-- Sweeping layered ocean waves -->
        <path d="M 36 140 C 66 90 116 80 156 108 C 142 104 128 112 132 126 C 158 134 184 132 208 118 L 208 210 L 36 210 Z" fill="url(#${seaId})"/>
        <path d="M 52 130 C 78 96 118 88 152 108 C 132 98 96 102 68 132 Z" fill="#E8FAFF"/>
        <path d="M 36 156 C 84 134 140 142 206 156 L 206 212 L 36 212 Z" fill="#072752"/>
        <path d="M 52 154 Q 94 144 134 154" fill="none" stroke="#62D8F2" stroke-width="2.4" stroke-linecap="round" opacity="0.65"/>`,
      breakout
    };
  }

  // 5. workouts — Red-Rock Monument Mesa (Round 2: dramatic Monument Valley mesas, zero keyhole look!)
  function sceneWorkouts(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('wo_sky');

    const skies = [
      ['#361B2E', '#9E3E2A', '#FF9F4D'],
      ['#2E224A', '#C94E26', '#FFB85C'],
      ['#262452', '#DE5C24', '#FFD275'],
      ['#1F1B47', '#E86320', '#FFE394'],
      ['#1A143B', '#F25A1D', '#FFF0B8']
    ][st];

    const sunX = 148;
    const sunY = Math.round(lerp(106, 82, t));
    const sunR = Math.round(lerp(16, 23, t));

    let breakout = '';
    if (st >= 3) {
      // Sunlit desert rays & blazing sun crown rise cleanly above the sanctuary gate lintel!
      breakout = `
        <g>
          <path d="M 94 34 A 26 26 0 0 1 146 34 Z" fill="#FF9F0A" stroke="#281108" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 104 34 A 16 16 0 0 1 136 34 Z" fill="#FFF0B8"/>
          ${st === 4 ? `<line x1="120" y1="5" x2="120" y2="15" stroke="#FFAA2E" stroke-width="3.2" stroke-linecap="round"/><line x1="92" y1="12" x2="98" y2="20" stroke="#FF9B24" stroke-width="2.8" stroke-linecap="round"/><line x1="148" y1="12" x2="142" y2="20" stroke="#FF9B24" stroke-width="2.8" stroke-linecap="round"/>` : ''}
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="56" x2="120" y2="174" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="56%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="52" y="56" width="136" height="156" fill="url(#${skyId})"/>
        <path d="M 60 78 Q 92 72 118 78 Q 90 83 60 82 Z" fill="#FFD8A6" opacity="0.34"/>
        <circle cx="${sunX}" cy="${sunY}" r="${sunR}" fill="#FFE494"/>
        <!-- Far flat-topped desert mesa -->
        <polygon points="54,144 68,116 106,116 118,144 134,144 146,124 176,124 186,144 186,180 54,180" fill="#B83E1C"/>
        <!-- Dramatic monumental foreground red-rock butte (left) & cliff spur (right) -->
        <polygon points="54,174 64,96 98,96 106,136 122,174" fill="#6E2212"/>
        <polygon points="84,96 98,96 106,136 122,174 92,174" fill="#E06224"/>
        <polygon points="186,174 176,116 154,122 140,174" fill="#47160C"/>
        <!-- Sunlit canyon floor trail winding past the butte -->
        <rect x="54" y="156" width="132" height="54" fill="#30110A"/>
        <path d="M 100 176 Q 124 156 132 142" fill="none" stroke="#FFC266" stroke-width="5" stroke-linecap="round"/>`,
      breakout
    };
  }

  // 6. trainingWeeks — The Stone Viaduct (Round 2: higher open sunset sky + stepped arched spans!)
  function sceneTrainingWeeks(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('tw_sky');

    const skies = [
      ['#2C2240', '#8A4F48', '#F2B872'],
      ['#2A1E45', '#B05538', '#FFC978'],
      ['#251B42', '#D4682A', '#FFD985'],
      ['#1E163B', '#E67A22', '#FFE89E'],
      ['#181133', '#F28B1D', '#FFF3BD']
    ][st];

    const archCount = st === 0 ? 2 : (st <= 2 ? 3 : 4);
    const spanW = 140 / archCount;
    let arches = '';
    for (let i = 0; i < archCount; i++) {
      const x0 = 50 + i * spanW;
      const cx = x0 + spanW / 2;
      const r = spanW * 0.35;
      // Clean full-height open viaduct arch revealing sunlit gorge & golden river below!
      arches += `<path d="M ${cx - r} 170 L ${cx - r} 142 A ${r} ${r} 0 0 1 ${cx + r} 142 L ${cx + r} 170 Z" fill="url(#${skyId})"/>`;
      arches += `<rect x="${cx - r}" y="159" width="${r * 2}" height="12" fill="#4D2620" opacity="0.45"/>`;
      arches += `<line x1="${cx - r * 0.65}" y1="164" x2="${cx + r * 0.65}" y2="164" stroke="#FFE08C" stroke-width="2" stroke-linecap="round" opacity="0.82"/>`;
    }

    let breakout = '';
    if (st >= 3) {
      breakout = `
        <g>
          <rect x="12" y="116" width="28" height="12" rx="2" fill="#B56526" stroke="#24120B" stroke-width="1.6"/>
          <rect x="200" y="116" width="28" height="12" rx="2" fill="#B56526" stroke="#24120B" stroke-width="1.6"/>
          ${st === 4 ? `<path d="M 96 24 A 24 24 0 0 1 144 24 Z" fill="#FFD36B" stroke="#2B140A" stroke-width="1.6"/>` : ''}
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="54" x2="120" y2="174" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="56%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="44" y="52" width="152" height="160" fill="url(#${skyId})"/>
        <circle cx="120" cy="${Math.round(lerp(104, 84, t))}" r="${Math.round(lerp(17, 24, t))}" fill="#FFE699"/>
        <!-- Sweeping valley hills behind viaduct -->
        <path d="M 44 134 Q 82 104 122 122 Q 160 100 196 128 L 196 184 L 44 184 Z" fill="#8C3E24"/>
        <!-- Silhouetted Stone Viaduct -->
        <rect x="44" y="118" width="152" height="58" fill="#3B1C16"/>
        <rect x="44" y="116" width="152" height="7" fill="#F0A854"/>
        ${arches}
        <rect x="44" y="164" width="152" height="44" fill="#211216"/>
        <path d="M 78 168 Q 120 163 162 168" fill="none" stroke="#FFCB70" stroke-width="2.6" stroke-linecap="round" opacity="0.72"/>`,
      breakout
    };
  }

  // 7. trainingHours — The Courtyard of Hours (Round 2: ZERO double sun, bolder 4-step gnomon, sweeping bright sandstone dial & crisp rotating shadow!)
  function sceneTrainingHours(idx, total) {
    const lv = Math.min(6, Math.max(0, idx));
    const skyId = uid('th_sky');
    const courtId = uid('th_ct');
    const beamId = uid('th_bm');

    // 7 deeply distinct skies across the 24-hour training cycle (10..1K)
    const skies = [
      ['#11183B', '#3E366E', '#D47B5E'], // 0: 10  — Cool pre-dawn first light (sun barely rising far-left)
      ['#192859', '#A34A3B', '#FFBA5A'], // 1: 25  — Warm amber early morning (diagonal sunbeam left)
      ['#103775', '#DF6D22', '#FFE07A'], // 2: 50  — Bright cerulean-to-gold mid-morning
      ['#112763', '#EB731A', '#FFF2AD'], // 3: 100 — Blazing High Noon (single zenith sun breaks dome!)
      ['#241645', '#D64A1C', '#FFC654'], // 4: 250 — Golden Afternoon (sun crosses right, shadow FLIPS left!)
      ['#170C2E', '#9C2524', '#FF8429'], // 5: 500 — Deep Crimson Dusk (low burning sunset right + courtyard lanterns!)
      ['#0A0D30', '#4A2B7A', '#FFBA4A']  // 6: 1K  — Full 24h Cycle (night moon left + sunrise gold right + grand meridian!)
    ][lv];

    // Single honest sun arc across the 7 levels (NO duplicate sun!)
    // lv 0: low far-left; lv 1: morning left; lv 2: high morning; lv 3: single sun AT zenith oculus;
    // lv 4: afternoon right; lv 5: low crimson sunset far-right; lv 6: radiant low sunrise-gold horizon right + moon left!
    const sunCoords = [
      [54, 120, 15],  // 10h: peeking over far-left terrace
      [68, 92, 16],   // 25h: risen early morning left
      [92, 74, 17],   // 50h: high morning left-center
      [120, 52, 22],  // 100h: SINGLE zenith sun straddling the dome crown!
      [164, 84, 19],  // 250h: golden afternoon right
      [182, 114, 21], // 500h: burning low sunset far-right
      [172, 102, 18]  // 1K: sunrise-gold sun right balancing silver moon left!
    ][lv];
    const [sx, sy, sunR] = sunCoords;

    // Bright sunlit sandstone courtyard floor (high contrast so the rotating dark shadow reads at 60 px!)
    const courtColors = [
      ['#A66B5A', '#5E3845'], // 10: pale pre-dawn stone
      ['#DE8D4E', '#7A3D2E'], // 25: warm sunlit sandstone
      ['#F5AA4E', '#964B24'], // 50: vivid golden stone
      ['#FFD06B', '#B85A22'], // 100: blinding high-noon sandstone
      ['#F79B42', '#823422'], // 250: rich afternoon ochre
      ['#C7542A', '#541E26'], // 500: crimson dusk sandstone
      ['#F5A446', '#401F3B']  // 1K: burnished meridian court
    ][lv];

    const isMorning = lv <= 2;
    const isNoon = lv === 3;
    const isAfternoon = lv === 4 || lv === 5;

    // Bolder 4-tier monumental stepped gnomon (80..148 wide!) — lit face FLIPS dramatically at afternoon!
    const gnomonRampFill = isMorning ? '#FFD06E' : (isNoon ? '#FFEA9E' : (lv === 6 ? '#FFE08A' : '#35182B'));
    const gnomonRampEdge = isMorning ? '#FFF8DB' : (isNoon ? '#FFFFFF' : (lv === 6 ? '#FFF8DB' : '#8A484C'));
    const gnomonWallFill = isMorning ? '#28152E' : (isNoon ? '#662D22' : (lv === 6 ? '#C95A22' : '#FFB042'));
    const gnomonWallEdge = isAfternoon ? '#FFF3C4' : (lv === 6 ? '#FFE89E' : '#4C2A42');

    // RAZOR-CRISP ROTATING CAST SHADOW sweeping across the bright sunlit sandstone courtyard (y=130..166)!
    const shadowPaths = [
      // 0 (10h, sun far-left): MASSIVE long dark shadow blanketing the ENTIRE right terrace!
      `<polygon points="130,132 208,128 208,166 130,166" fill="#17102B" opacity="0.90"/>`,
      // 1 (25h, early morning left): Bold diagonal shadow sweeping 2/3 across right courtyard
      `<polygon points="132,138 198,142 204,166 132,166" fill="#1E112B" opacity="0.86"/>`,
      // 2 (50h, high morning): Shorter crisp shadow wedge to right-center
      `<polygon points="134,144 176,149 182,166 134,166" fill="#261326" opacity="0.82"/>`,
      // 3 (100h, HIGH NOON): Tight compact shadow pooled directly underneath the gnomon!
      `<polygon points="78,154 152,154 156,164 74,164" fill="#2E131D" opacity="0.82"/>`,
      // 4 (250h, afternoon right): DRAMATIC FLIP! Crisp shadow sweeps across LEFT half of bright stone court!
      `<polygon points="44,142 132,140 132,166 36,166" fill="#1B0E29" opacity="0.86"/>`,
      // 5 (500h, crimson dusk right): EPIC long shadow enveloping the ENTIRE left courtyard!
      `<polygon points="32,126 132,134 132,166 32,166" fill="#120820" opacity="0.92"/>`,
      // 6 (1K, 24h cycle): Clean dual architectural dusk-and-dawn edge shadows framing the blazing center!
      `<polygon points="32,140 82,152 82,166 32,166" fill="#120E30" opacity="0.82"/><polygon points="150,152 208,140 208,166 150,166" fill="#120E30" opacity="0.82"/>`
    ][lv];

    // Crisp vector diagonal sunbeam rotating clockwise with the sun!
    const lightShafts = [
      `<polygon points="${sx},${sy - 10} 136,84 136,136 ${sx},${sy + 14}" fill="url(#${beamId})" opacity="0.24"/>`,
      `<polygon points="${sx - 10},${sy + 8} ${sx + 14},${sy - 8} 152,156 76,156" fill="url(#${beamId})" opacity="0.34"/>`,
      `<polygon points="${sx - 14},${sy + 6} ${sx + 16},${sy - 6} 150,156 76,156" fill="url(#${beamId})" opacity="0.36"/>`,
      `<polygon points="92,50 148,50 172,158 68,158" fill="url(#${beamId})" opacity="0.40"/>`,
      `<polygon points="${sx - 14},${sy - 8} ${sx + 14},${sy + 10} 156,156 80,156" fill="url(#${beamId})" opacity="0.34"/>`,
      `<polygon points="${sx - 12},${sy - 12} ${sx + 8},${sy + 12} 154,156 108,156" fill="url(#${beamId})" opacity="0.30"/>`,
      `<polygon points="158,86 184,114 148,158 76,158" fill="url(#${beamId})" opacity="0.30"/>`
    ][lv];

    // Engraved hour-dial arc inside the dome: lit golden ticks count upward 1..7 across the 7 levels!
    let hourTicks = '';
    const litTicks = lv + 1;
    for (let i = 0; i < 7; i++) {
      const a = lerp(Math.PI * 0.87, Math.PI * 0.13, i / 6);
      const r1 = 60;
      const r2 = i === 3 ? 70 : 67;
      const x1 = 120 + Math.cos(a) * r1;
      const y1 = 138 - Math.sin(a) * r1;
      const x2 = 120 + Math.cos(a) * r2;
      const y2 = 138 - Math.sin(a) * r2;
      const lit = i < litTicks;
      hourTicks += `<line x1="${x1.toFixed(1)}" y1="${y1.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${y2.toFixed(1)}" stroke="${lit ? '#FFE699' : '#FFFFFF'}" stroke-width="${lit ? 2.6 : 1.5}" stroke-linecap="round" opacity="${lit ? 0.94 : 0.25}"/>`;
    }

    // Lit terrace stone braziers waking up at dusk (500h) and all-night cycle (1K)
    let lanterns = '';
    if (lv >= 5) {
      lanterns = `
        <circle cx="54" cy="134" r="3.8" fill="#FFE694"/>
        <circle cx="72" cy="144" r="2.8" fill="#FFB238"/>
        <circle cx="186" cy="134" r="3.8" fill="#FFE694"/>
        <circle cx="168" cy="144" r="2.8" fill="#FFB238"/>`;
    }

    // Twilight / 24h crescent moon & crisp stars
    let nightSky = '';
    if (lv === 0) {
      nightSky = `<circle cx="162" cy="78" r="1.5" fill="#E6E0FF" opacity="0.72"/><circle cx="132" cy="68" r="1.3" fill="#E6E0FF" opacity="0.58"/>`;
    } else if (lv === 5) {
      nightSky = `<circle cx="66" cy="76" r="1.8" fill="#FFECC2" opacity="0.88"/><circle cx="96" cy="66" r="1.5" fill="#FFE6A8" opacity="0.78"/><circle cx="52" cy="96" r="1.3" fill="#DFD4FF" opacity="0.7"/>`;
    } else if (lv === 6) {
      nightSky = `
        <!-- Left half cosmic midnight sky & luminous silver crescent moon balancing sunrise on the right! -->
        <path d="M 30 48 L 122 48 L 106 138 L 30 138 Z" fill="#0B0F38" opacity="0.62"/>
        <path d="M 68 78 A 13 13 0 1 0 84 95 A 10 10 0 1 1 68 78 Z" fill="#F2ECFF"/>
        <circle cx="52" cy="100" r="1.5" fill="#DFD4FF"/>
        <circle cx="98" cy="68" r="1.8" fill="#FFF3C2"/>
        <circle cx="144" cy="66" r="1.6" fill="#FFE699"/>`;
    }

    // HONEST ARCHITECTURAL BREAKOUTS (ZERO duplicate suns!)
    let breakout = '';
    if (lv === 3) {
      // 100h (HIGH NOON): The ONE zenith sun cleanly hugs the dome curvature with crisp rays (no flat gap!)
      breakout = `
        <g>
          <path d="M 88 45 A 32 32 0 0 1 152 45 A 98 98 0 0 0 88 45 Z" fill="#FF9F0A" stroke="#241008" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 101 43 A 19 19 0 0 1 139 43 A 98 98 0 0 0 101 43 Z" fill="#FFF6CC"/>
          <line x1="120" y1="6" x2="120" y2="14" stroke="#E07D08" stroke-width="3.4" stroke-linecap="round"/>
          <line x1="92" y1="15" x2="98" y2="22" stroke="#D96E08" stroke-width="2.8" stroke-linecap="round"/>
          <line x1="148" y1="15" x2="142" y2="22" stroke="#D96E08" stroke-width="2.8" stroke-linecap="round"/>
        </g>`;
    } else if (lv === 4) {
      // 250h (GOLDEN AFTERNOON): Sculpted brass meridian quadrant arc + afternoon rays fanning cleanly from UPPER-RIGHT!
      breakout = `
        <g>
          <path d="M 78 48 A 46 46 0 0 1 162 48" fill="none" stroke="#241008" stroke-width="6.8" stroke-linecap="round"/>
          <path d="M 78 48 A 46 46 0 0 1 162 48" fill="none" stroke="#FFB84D" stroke-width="3.2" stroke-linecap="round"/>
          <polygon points="120,16 125,26 120,34 115,26" fill="#FFE699" stroke="#241008" stroke-width="1.4"/>
          <line x1="178" y1="42" x2="190" y2="32" stroke="#D96E08" stroke-width="3.2" stroke-linecap="round"/>
          <line x1="192" y1="58" x2="206" y2="52" stroke="#CC5B08" stroke-width="3" stroke-linecap="round"/>
          <line x1="164" y1="29" x2="172" y2="17" stroke="#E68814" stroke-width="2.8" stroke-linecap="round"/>
        </g>`;
    } else if (lv === 5) {
      // 500h (CRIMSON DUSK): Bold double-arch brass observatory astrolabe crest + dusk star glints crowning the dome!
      breakout = `
        <g>
          <path d="M 66 54 A 58 58 0 0 1 174 54" fill="none" stroke="#220D08" stroke-width="7.2" stroke-linecap="round"/>
          <path d="M 66 54 A 58 58 0 0 1 174 54" fill="none" stroke="#FF9B38" stroke-width="3.6" stroke-linecap="round"/>
          <path d="M 90 44 Q 120 20 150 44" fill="none" stroke="#220D08" stroke-width="5.6" stroke-linecap="round"/>
          <path d="M 90 44 Q 120 20 150 44" fill="none" stroke="#FFE082" stroke-width="2.6" stroke-linecap="round"/>
          <path d="M 120 4 L 122.8 11 L 129.5 13.8 L 122.8 16.6 L 120 23.6 L 117.2 16.6 L 110.5 13.8 L 117.2 11 Z" fill="#FFE699" stroke="#220D08" stroke-width="1.1"/>
          <circle cx="76" cy="24" r="2.6" fill="#DFD4FF" stroke="#220D08" stroke-width="0.9"/>
        </g>`;
    } else if (lv === 6) {
      // 1K (FULL 24-HOUR CYCLE): Grand pierced Brass Armillary / Celestial Meridian Observatory Crown (NO duplicate sun!)
      breakout = `
        <g>
          <!-- Sweeping outer celestial brass meridian ring cradling the entire dome -->
          <path d="M 52 64 A 72 72 0 0 1 188 64" fill="none" stroke="#1E0C08" stroke-width="8.2" stroke-linecap="round"/>
          <path d="M 52 64 A 72 72 0 0 1 188 64" fill="none" stroke="#FFD978" stroke-width="4.2" stroke-linecap="round"/>
          <!-- Inner pierced architectural astrolabe arch & meridian sighting spokes -->
          <path d="M 78 48 A 44 44 0 0 1 162 48" fill="none" stroke="#1E0C08" stroke-width="6.5" stroke-linecap="round"/>
          <path d="M 78 48 A 44 44 0 0 1 162 48" fill="none" stroke="#FFA838" stroke-width="3.2" stroke-linecap="round"/>
          <line x1="120" y1="16" x2="120" y2="38" stroke="#1E0C08" stroke-width="4.6" stroke-linecap="round"/>
          <line x1="120" y1="16" x2="120" y2="38" stroke="#FFF2C2" stroke-width="2.2" stroke-linecap="round"/>
          <line x1="94" y1="26" x2="104" y2="41" stroke="#FFE082" stroke-width="2" stroke-linecap="round"/>
          <line x1="146" y1="26" x2="136" y2="41" stroke="#FFE082" stroke-width="2" stroke-linecap="round"/>
          <!-- Crowning zenith compass diamond & flanking night/day star finials -->
          <path d="M 120 0 L 123.2 7.5 L 131 10.6 L 123.2 13.7 L 120 21.2 L 116.8 13.7 L 109 10.6 L 116.8 7.5 Z" fill="#FFF8D4" stroke="#1E0C08" stroke-width="1.2"/>
          <path d="M 64 20 L 66.2 25.2 L 71.4 27.4 L 66.2 29.6 L 64 34.8 L 61.8 29.6 L 56.6 27.4 L 61.8 25.2 Z" fill="#E8DEFF" stroke="#1E0C08" stroke-width="1"/>
          <path d="M 176 20 L 178.2 25.2 L 183.4 27.4 L 178.2 29.6 L 176 34.8 L 173.8 29.6 L 168.6 27.4 L 173.8 25.2 Z" fill="#FFE082" stroke="#1E0C08" stroke-width="1"/>
        </g>`;
    }

    return {
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="50" x2="120" y2="144" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${skies[0]}"/>
          <stop offset="56%" stop-color="${skies[1]}"/>
          <stop offset="100%" stop-color="${skies[2]}"/>
        </linearGradient>
        <linearGradient id="${courtId}" x1="120" y1="122" x2="120" y2="174" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${courtColors[0]}"/>
          <stop offset="100%" stop-color="${courtColors[1]}"/>
        </linearGradient>
        <linearGradient id="${beamId}" x1="${sx}" y1="${sy}" x2="120" y2="162" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#FFF8D6"/>
          <stop offset="100%" stop-color="#FF9F0A" stop-opacity="0.08"/>
        </linearGradient>`,
      inside: `
        <rect x="30" y="48" width="180" height="160" fill="url(#${skyId})"/>
        ${nightSky}
        <!-- Sweeping celestial meridian dial arc inside the dome sky -->
        <path d="M 56 138 A 64 64 0 0 1 184 138" fill="none" stroke="#FFE6A3" stroke-width="1.7" opacity="0.4"/>
        ${hourTicks}
        <!-- Single Honest Moving Sun Disk -->
        <circle cx="${sx}" cy="${sy}" r="${sunR}" fill="#FFCE54"/>
        <circle cx="${sx}" cy="${sy}" r="${Math.round(sunR * 0.64)}" fill="#FFF8DC"/>
        <!-- Rotating golden sunlight shaft -->
        ${lightShafts}
        <!-- Distant flanking sandstone amphitheater terrace walls (lit on sun-facing wing, shaded opposite!) -->
        <path d="M 32 124 Q 64 114 94 130 L 94 150 L 32 150 Z" fill="${isAfternoon ? '#33172B' : '#A64E28'}"/>
        <path d="M 208 124 Q 176 114 146 130 L 146 150 L 208 150 Z" fill="${isMorning ? '#33172B' : '#A64E28'}"/>
        <!-- Bright sunlit curved sandstone sundial courtyard floor & engraved concentric hour-rings -->
        <path d="M 32 134 Q 120 122 208 134 L 208 206 L 32 206 Z" fill="url(#${courtId})"/>
        <path d="M 46 144 Q 120 134 194 144" fill="none" stroke="#FFF4D4" stroke-width="1.8" opacity="0.52"/>
        <path d="M 60 154 Q 120 146 180 154" fill="none" stroke="#FFF4D4" stroke-width="1.5" opacity="0.36"/>
        <!-- RAZOR-CRISP MOVING CAST SHADOW sweeping across the sandstone dial floor! -->
        ${shadowPaths}
        <!-- MONUMENTAL 4-TIER STEPPED STONE GNOMON (bold asymmetric architectural silhouette readable at 38 px!) -->
        <path d="M 74 155 L 88 155 L 88 140 L 102 140 L 102 124 L 116 124 L 116 106 L 128 106 L 128 86 L 134 86 L 134 155 Z" fill="${gnomonRampFill}"/>
        <path d="M 74 155 L 88 140 L 102 124 L 116 106 L 131 86" fill="none" stroke="${gnomonRampEdge}" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>
        <!-- Sheer right vertical wall (flips dramatically from dark violet shadow in morning to molten gold in afternoon!) -->
        <polygon points="134,86 152,155 134,155" fill="${gnomonWallFill}"/>
        <line x1="134" y1="86" x2="152" y2="155" stroke="${gnomonWallEdge}" stroke-width="1.8" opacity="0.88"/>
        <!-- Recessed vaulted archway piercing the gnomon base -->
        <path d="M 114 155 L 114 142 A 7.5 7.5 0 0 1 129 142 L 129 155 Z" fill="#180D24"/>
        ${lanterns}`,
      breakout
    };
  }

  // 8. distance — The Cross-Country Road (Panoramic Waystone)
  function sceneDistance(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('di_sky');

    const skies = [
      ['#24567A', '#569BC2', '#F5E5B8'],
      ['#1F4E8C', '#4690D6', '#FFD994'],
      ['#253C7A', '#C96E38', '#FFE099'],
      ['#1B2B63', '#D96432', '#FFD17D'],
      ['#171D4F', '#8A488C', '#FFB366']
    ][st];

    const hillLeft  = st <= 1 ? '#1F6B4E' : (st === 2 ? '#C45A23' : '#9E3E1E');
    const hillRight = st <= 1 ? '#29805C' : (st === 2 ? '#DF7624' : '#C9621E');

    let breakout = '';
    if (st >= 3) {
      breakout = `
        <g>
          <polygon points="74,36 102,14 128,36" fill="#2A4682"/>
          <polygon points="102,14 114,25 102,22 92,25" fill="#EEF6FF"/>
          <polygon points="116,36 146,10 174,36" fill="#1C3163"/>
          <polygon points="146,10 159,23 146,20 135,23" fill="#FFF2DB"/>
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="40" x2="120" y2="126" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="58%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="30" y="38" width="180" height="172" fill="url(#${skyId})"/>
        <circle cx="120" cy="${Math.round(lerp(106, 84, t))}" r="${Math.round(lerp(15, 22, t))}" fill="#FFE79E"/>
        ${st >= 2 ? `<polygon points="32,122 64,96 98,118 142,92 178,112 208,98 208,136 32,136" fill="${st >= 4 ? '#342B66' : '#7D3B2A'}"/>` : ''}
        <path d="M 32 124 Q 76 112 120 124 L 120 208 L 32 208 Z" fill="${hillLeft}"/>
        <path d="M 120 124 Q 166 110 208 126 L 208 208 L 120 208 Z" fill="${hillRight}"/>
        <path d="M 74 206 C 92 168 106 146 117 123 L 123 123 C 134 146 148 168 166 206 Z" fill="#1E2330"/>
        <path d="M 120 128 L 120 138 M 120 146 L 120 162" stroke="#FFE082" stroke-width="3.2" stroke-linecap="round"/>`,
      breakout
    };
  }

  // 9. sports — The Four-Terrain Confluence (Round 2: organic flowing coastal river, terraced canyon & pines!)
  function sceneSports(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('sp_sky');

    let breakout = '';
    if (st >= 3) {
      breakout = `
        <g>
          <polygon points="100,34 120,10 140,34" fill="#1B6AD6"/>
          <polygon points="120,10 130,23 120,20 110,23" fill="#F2F8FF"/>
          ${st === 4 ? `<circle cx="120" cy="4" r="2.6" fill="#FFE082"/>` : ''}
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="32" x2="120" y2="146" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#14326E"/>
        <stop offset="56%" stop-color="#2282E6"/>
        <stop offset="100%" stop-color="#FFE19E"/>
      </linearGradient>`,
      inside: `
        <rect x="44" y="32" width="152" height="178" fill="url(#${skyId})"/>
        <circle cx="120" cy="${Math.round(lerp(90, 70, t))}" r="${Math.round(lerp(15, 21, t))}" fill="#FFD873"/>
        <!-- Center snow-crowned alpine peak rising into the upper lobe -->
        <polygon points="74,148 120,76 166,148" fill="#195EC2"/>
        <polygon points="120,76 166,148 120,148" fill="#0E3B82"/>
        <polygon points="120,76 135,101 120,95 105,101" fill="#F2F8FF"/>
        <!-- Left terraced warm orange canyon bluff (organic curved layers) -->
        <path d="M 44 118 Q 76 112 108 140 L 108 208 L 44 208 Z" fill="#F27D1A"/>
        <path d="M 44 138 Q 74 134 102 158 L 102 208 L 44 208 Z" fill="#BD4716"/>
        <!-- Right rolling emerald pine ridge -->
        <path d="M 196 116 Q 164 112 132 142 L 132 208 L 196 208 Z" fill="#28B55B"/>
        <path d="M 196 138 Q 166 136 138 158 L 138 208 L 196 208 Z" fill="#136E38"/>
        <!-- Sweeping coastal blue river curving gracefully into the valley -->
        <path d="M 94 208 C 102 174 118 158 118 138 C 122 156 138 172 146 208 Z" fill="#0A84FF"/>
        <path d="M 110 162 Q 120 158 130 162" fill="none" stroke="#BEEBFF" stroke-width="2.4" stroke-linecap="round"/>`,
      breakout
    };
  }

  // 10. weightLifted — The Mountain Forge (Round 2: vaulted basalt masonry, graphic layered flames, unmistakable horned blacksmith anvil & bold chimney flare!)
  function sceneWeightLifted(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const hearthId = uid('wl_h');
    const wallId = uid('wl_w');

    const coreStops = [
      ['#52120E', '#A82A14', '#FF7824'], // 10: first dark coals
      ['#6E190E', '#CE4012', '#FF9B24'], // 50: catching fire
      ['#8A220E', '#EB5C10', '#FFBE36'], // 100: roaring hearth
      ['#A62E0C', '#FF7808', '#FFE066'], // 250: bright foundry
      ['#BD3B0A', '#FF8E0A', '#FFF0A0'], // 500: high-heat smelter
      ['#D14A08', '#FFA212', '#FFF7C9'], // 1K: mountain forge
      ['#E05A06', '#FFB622', '#FFFFFF']  // 2.5K: volcano crucible
    ][Math.min(6, idx)];

    // Flame height rises progressively behind the horned anvil!
    const fTop = Math.round(lerp(116, 58, t));
    const fSpread = Math.round(lerp(24, 46, t));

    // Geometric flying forge sparks
    const sparkPts = [[82,82],[158,86],[96,64],[144,62],[118,52],[72,98],[168,98]];
    let embers = '';
    for (let i = 0; i < Math.min(sparkPts.length, idx + 1); i++) {
      const [ex, ey] = sparkPts[i];
      embers += `<polygon points="${ex},${ey - 3.6} ${ex + 2.6},${ey} ${ex},${ey + 3.6} ${ex - 2.6},${ey}" fill="#FFE694"/>`;
    }

    let breakout = '';
    if (idx >= 3) {
      // Bold asymmetric leaping furnace flare & forge sparks with dark cast-iron edge (holds on light & dark!)
      const tipY = [28, 28, 28, 13, 9, 5, 2][Math.min(6, idx)];
      breakout = `
        <g>
          <path d="M 90 30 C 98 ${tipY + 12} 112 ${tipY + 2} 122 ${tipY} C 128 ${tipY + 12} 142 ${tipY + 14} 152 30 Z" fill="#FF660A" stroke="#1E100E" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 102 30 C 108 ${tipY + 16} 116 ${tipY + 8} 121 ${tipY + 7} C 127 ${tipY + 16} 134 ${tipY + 18} 140 30 Z" fill="#FFE899"/>
          ${idx >= 4 ? `<path d="M 136 28 C 142 18 150 14 154 12 C 154 20 150 26 146 30 Z" fill="#FF8C1A" stroke="#1E100E" stroke-width="1.3"/>` : ''}
          <polygon points="82,18 85,22 82,26 79,22" fill="#FFB238" stroke="#1E100E" stroke-width="0.9"/>
          <polygon points="160,14 163,18 160,22 157,18" fill="#FFE38A" stroke="#1E100E" stroke-width="0.9"/>
          ${idx >= 5 ? `<polygon points="62,38 66,42 62,46 58,42" fill="#FF8C1A" stroke="#1E100E" stroke-width="0.9"/><polygon points="180,38 184,42 180,46 176,42" fill="#FFAE33" stroke="#1E100E" stroke-width="0.9"/>` : ''}
          ${idx === 6 ? `<polygon points="122,0 124.5,6.5 131,9 124.5,11.5 122,18 119.5,11.5 113,9 119.5,6.5" fill="#FFF8D6" stroke="#24120B" stroke-width="1"/>` : ''}
        </g>`;
    }

    return {
      defs: `
        <linearGradient id="${hearthId}" x1="120" y1="62" x2="120" y2="174" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${coreStops[0]}"/>
          <stop offset="56%" stop-color="${coreStops[1]}"/>
          <stop offset="100%" stop-color="${coreStops[2]}"/>
        </linearGradient>
        <linearGradient id="${wallId}" x1="120" y1="38" x2="120" y2="180" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#2E2226"/>
          <stop offset="100%" stop-color="#171113"/>
        </linearGradient>`,
      inside: `
        <rect x="34" y="34" width="172" height="176" fill="url(#${wallId})"/>
        <!-- Heavy vaulted stone furnace mouth -->
        <path d="M 58 176 L 58 110 A 62 60 0 0 1 182 110 L 182 176 Z" fill="url(#${hearthId})"/>
        <!-- Inner recessed stone arch rib -->
        <path d="M 58 176 L 58 110 A 62 60 0 0 1 182 110 L 182 176" fill="none" stroke="#160F12" stroke-width="5"/>
        <!-- Graphic layered forge flames (Charley Harper flat tongues, NOT a lightbulb circle!) -->
        <path d="M ${120 - fSpread} 166 C ${120 - fSpread * 0.9} 122 ${120 - fSpread * 0.35} ${fTop + 26} 120 ${fTop} C ${120 + fSpread * 0.35} ${fTop + 26} ${120 + fSpread * 0.9} 122 ${120 + fSpread} 166 Z" fill="${coreStops[1]}"/>
        <path d="M ${120 - fSpread * 0.66} 166 C ${120 - fSpread * 0.55} 130 ${120 - fSpread * 0.2} ${fTop + 36} 120 ${fTop + 18} C ${120 + fSpread * 0.2} ${fTop + 36} ${120 + fSpread * 0.55} 130 ${120 + fSpread * 0.66} 166 Z" fill="${coreStops[2]}"/>
        ${idx >= 4 ? `<path d="M 102 166 Q 112 126 120 106 Q 128 126 138 166 Z" fill="#FFF8D8"/>` : ''}
        <!-- Glowing molten iron floor trough -->
        <rect x="64" y="160" width="112" height="10" rx="4" fill="${coreStops[2]}" opacity="0.9"/>
        <!-- Unmistakable Heavy Horned Blacksmith Anvil silhouetted against the fire -->
        <path d="M 74 142 L 154 142 L 154 150 L 138 152 L 142 168 L 104 168 L 108 152 L 94 150 Q 82 148 74 142 Z" fill="#1A1316"/>
        <path d="M 78 142 L 152 142" stroke="${coreStops[2]}" stroke-width="2.2"/>
        <!-- Flanking dark masonry hearth piers -->
        <polygon points="36,154 68,154 74,178 36,178" fill="#1A1316"/>
        <polygon points="204,154 172,154 166,178 204,178" fill="#1A1316"/>
        ${embers}`,
      breakout
    };
  }

  // 11. strengthRecords — The Granite Monolith Spire (Tall Faceted Obelisk)
  function sceneStrengthRecords(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('sr_sky');

    const skies = [
      ['#1A1B2E', '#4F354A', '#D97B4A'],
      ['#181A33', '#6E3942', '#F09042'],
      ['#161836', '#944336', '#FFAD47'],
      ['#141533', '#B84F2A', '#FFC85C'],
      ['#12122E', '#CF5C24', '#FFE48F']
    ][st];

    const spireY = Math.round(lerp(86, 46, t));
    let breakout = '';
    if (st >= 3) {
      const tipY = st === 4 ? 4 : 11;
      breakout = `
        <g>
          <polygon points="120,${tipY} 138,44 102,44" fill="#23212E"/>
          <polygon points="120,${tipY} 138,44 120,44" fill="#FFAA38"/>
          ${st === 4 ? `<line x1="120" y1="${tipY}" x2="120" y2="44" stroke="#FFF1C2" stroke-width="1.8"/>` : ''}
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="30" x2="120" y2="174" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="56%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="58" y="30" width="124" height="178" fill="url(#${skyId})"/>
        <circle cx="144" cy="${Math.round(lerp(106, 78, t))}" r="${Math.round(lerp(14, 20, t))}" fill="#FFE191"/>
        <!-- Dramatic thin sunlit cloud bar behind spire -->
        <path d="M 66 112 Q 112 106 168 112 Q 134 117 66 116 Z" fill="#FFE6A8" opacity="0.34"/>
        <!-- Flanking dark highland cliffs -->
        <polygon points="62,174 86,120 108,174" fill="#252330"/>
        <polygon points="132,174 156,124 178,174" fill="#3B2B30"/>
        <!-- Towering split-lit chiseled granite spire -->
        <polygon points="120,${spireY} 154,176 86,176" fill="#23212E"/>
        <polygon points="120,${spireY} 154,176 120,176" fill="#EB8228"/>
        <polygon points="120,${spireY} 134,176 120,176" fill="#FFD175" opacity="${st >= 2 ? 0.88 : 0.48}"/>`,
      breakout
    };
  }

  // 12. goodNights — The Sleeping Bay at Night (Round 2: REAL terraced coastal rooflines, harbor jetty, painted aurora ribbon & luminous moon!)
  function sceneGoodNights(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const skyId = uid('gn_sky');
    const waterId = uid('gn_wat');
    const aurId = uid('gn_aur');

    const skies = [
      ['#151133', '#2B2261', '#51419E'], // 1: quiet dusk
      ['#140F33', '#312570', '#644FBA'], // 7: moonrise
      ['#130E30', '#382980', '#7962D1'], // 30: calm moonlit cove
      ['#110C2E', '#412F91', '#8F76E6'], // 60: glowing harbor
      ['#0E0929', '#422F9C', '#A48CFF'], // 100: CELEBRATION HERO
      ['#0C0724', '#4835AA', '#B59EFF'], // 200: starlit sanctuary
      ['#0A0620', '#503BB8', '#C6B3FF']  // 365: year of still waters
    ][Math.min(6, idx)];

    // Curated hillside village windows anchored inside real gabled waterfront silhouettes!
    // Literally scales: 2 -> 4 -> 7 -> 11 -> 16 -> 21 -> 26 lit windows!
    const allWindows = [
      // Left waterfront cottages (low tier)
      [75,134], [83,134], [95,136], [103,136],
      // Left upper gable houses
      [79,124], [89,125], [100,126],
      // Right harbor terrace houses (low tier)
      [146,134], [154,134], [164,135], [137,137],
      // Right upper hillside villas
      [150,124], [160,125], [170,126],
      // High village ridge & far headland cottages
      [68,131], [74,117], [84,116], [112,137],
      [143,117], [156,116], [175,133],
      // Distant spire & cove lanterns
      [62,136], [92,117], [126,137], [166,118], [180,137]
    ];
    const targetCounts = [2, 4, 7, 11, 16, 21, 26];
    const winCount = targetCounts[Math.min(6, idx)];

    let windowsSvg = '';
    let reflSvg = '';
    for (let i = 0; i < winCount; i++) {
      const [wx, wy] = allWindows[i];
      const warm = i % 3 === 0 ? '#FFE89E' : '#FFC954';
      windowsSvg += `<rect x="${wx}" y="${wy}" width="4.4" height="5.4" rx="0.8" fill="${warm}"/>`;
      if (i % 2 === 0 || i < 7) {
        const ry = 151 + (i % 3) * 4.8;
        reflSvg += `<rect x="${wx - 0.4}" y="${ry}" width="5.2" height="2.2" rx="1" fill="${warm}" opacity="${i < 8 ? '0.64' : '0.40'}"/>`;
      }
    }

    // Silhouetted terraced coastal village rooflines & harbor jetty (makes windows feel architectural!)
    const villageRoofs = `
      <!-- Left gabled hillside cottages -->
      <path d="M 60 146 L 60 128 L 69 121 L 78 128 L 78 113 L 86 108 L 94 113 L 94 121 L 103 116 L 110 122 L 110 132 L 118 132 L 118 146 Z" fill="#140E30"/>
      <!-- Right terraced harbor town & slender chapel/lighthouse spire on point -->
      <path d="M 132 146 L 132 132 L 140 128 L 140 113 L 149 107 L 158 113 L 158 119 L 167 113 L 175 120 L 175 127 L 185 124 L 185 146 Z" fill="#140E30"/>
      ${idx >= 3 ? `<polygon points="178,125 181,106 184,125" fill="#1A133D"/><circle cx="181" cy="108" r="1.8" fill="#FFE699"/>` : ''}
      <!-- Quiet wooden harbor jetty stretching into the dark bay -->
      <path d="M 56 146 L 96 146 L 96 149 L 56 149 Z M 152 146 L 188 146 L 188 149 L 152 149 Z" fill="#0D0921"/>`;

    // Moon phases inside sky
    let moonInside = '';
    if (idx === 0) {
      moonInside = `<path d="M 124 68 A 14 14 0 1 0 138 86 A 11 11 0 1 1 124 68 Z" fill="#EFE9FF"/>`;
    } else if (idx === 1) {
      moonInside = `<path d="M 120 62 A 15 15 0 1 0 136 82 A 10 10 0 1 1 120 62 Z" fill="#F2ECFF"/>`;
    } else if (idx === 2) {
      moonInside = `<path d="M 120 58 A 16 16 0 1 0 120 90 A 6 16 0 0 0 120 58 Z" fill="#F5F0FF"/>`;
    } else if (idx === 3) {
      moonInside = `<circle cx="120" cy="70" r="19" fill="#DFD4FF" opacity="0.22"/><circle cx="120" cy="70" r="14" fill="#F7F2FF"/>`;
    } else {
      moonInside = `
        <circle cx="120" cy="58" r="34" fill="#D5C7FF" opacity="0.14"/>
        <circle cx="120" cy="58" r="23" fill="#EDE6FF" opacity="0.24"/>`;
    }

    const starPts = [[78,66],[162,64],[94,54],[148,54],[66,86],[174,84]];
    let stars = '';
    for (let i = 0; i < Math.min(starPts.length, idx + 1); i++) {
      const [sx, sy] = starPts[i];
      stars += `<circle cx="${sx}" cy="${sy}" r="${i < 2 ? 1.8 : 1.3}" fill="#F2ECFF" opacity="0.88"/>`;
    }

    const auroraInside = idx >= 4
      ? `<path d="M 46 86 Q 92 64 126 78 Q 158 90 194 68 L 194 80 Q 156 102 122 89 Q 88 76 46 96 Z" fill="url(#${aurId})" opacity="${idx === 6 ? '0.52' : '0.36'}"/>`
      : '';

    let breakout = '';
    if (idx >= 4) {
      // Smooth sculpted aurora ribbon cradling the moongate crown + enameled moon rim (crisp on white & black!)
      const moonR = idx === 4 ? 16.5 : (idx === 5 ? 18.5 : 20);
      const moonCY = idx === 4 ? 32 : (idx === 5 ? 29 : 26);
      breakout = `
        <g>
          ${idx >= 5 ? `<path d="M 46 58 C 72 28 96 22 120 26 C 144 30 168 24 194 56 C 170 38 146 42 120 38 C 94 34 70 40 46 58 Z" fill="url(#${aurId})" stroke="#261B54" stroke-width="1.3" opacity="${idx === 6 ? '0.92' : '0.78'}"/>` : ''}
          ${idx === 6 ? `<path d="M 60 64 C 84 40 102 36 120 38 C 140 40 158 38 182 62 C 160 48 140 50 120 48 C 100 46 80 50 60 64 Z" fill="#FFE6A3" opacity="0.62"/>` : ''}
          <circle cx="120" cy="${moonCY}" r="${moonR + 4.5}" fill="#7C63D6" opacity="0.26"/>
          <circle cx="120" cy="${moonCY}" r="${moonR}" fill="#F8F4FF" stroke="#2B1F5C" stroke-width="2.2"/>
          <circle cx="${120 - 4.5}" cy="${moonCY - 3}" r="${Math.round(moonR * 0.22)}" fill="#D7CAFF" opacity="0.72"/>
          <circle cx="${120 + 5}" cy="${moonCY + 4}" r="${Math.round(moonR * 0.14)}" fill="#D7CAFF" opacity="0.56"/>
          <path d="M 78 26 L 80 31.5 L 85.5 33.5 L 80 35.5 L 78 41 L 76 35.5 L 70.5 33.5 L 76 31.5 Z" fill="#FFE6A3" stroke="#261B54" stroke-width="0.9"/>
          <path d="M 164 22 L 165.8 26.2 L 170 28 L 165.8 29.8 L 164 34 L 162.2 29.8 L 158 28 L 162.2 26.2 Z" fill="#E6DCFF" stroke="#261B54" stroke-width="0.9"/>
        </g>`;
    }

    // Quiet anchored lantern boat in the harbor bay on milestone levels 100+
    const harborBoat = idx >= 4
      ? `<path d="M 122 153 L 136 153 L 133 156.5 L 125 156.5 Z" fill="#0B071F"/><polygon points="129,143 134,152 129,152" fill="#DFD4FF" opacity="0.82"/><circle cx="126.5" cy="151" r="1.4" fill="#FFE28A"/>`
      : '';

    return {
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="148" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${skies[0]}"/>
          <stop offset="60%" stop-color="${skies[1]}"/>
          <stop offset="100%" stop-color="${skies[2]}"/>
        </linearGradient>
        <linearGradient id="${waterId}" x1="120" y1="146" x2="120" y2="196" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#251B57"/>
          <stop offset="100%" stop-color="#0F0A26"/>
        </linearGradient>
        <linearGradient id="${aurId}" x1="38" y1="22" x2="202" y2="74" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#9A7DFF"/>
          <stop offset="55%" stop-color="#DDD1FF"/>
          <stop offset="100%" stop-color="#FFE194"/>
        </linearGradient>`,
      inside: `
        <rect x="42" y="34" width="156" height="176" fill="url(#${skyId})"/>
        ${auroraInside}
        ${stars}
        ${moonInside}
        <!-- Far bay mountain headland -->
        <path d="M 42 134 Q 82 94 124 126 Q 162 98 198 132 L 198 150 L 42 150 Z" fill="#2A1F59"/>
        <!-- Curving harbor amphitheater hillside -->
        <path d="M 42 124 Q 76 108 112 135 Q 120 140 128 135 Q 164 110 198 124 L 198 148 L 42 148 Z" fill="#1A133A"/>
        ${villageRoofs}
        <!-- Calm still harbor bay water -->
        <rect x="42" y="146" width="156" height="62" fill="url(#${waterId})"/>
        <!-- Moon shimmer path across the bay -->
        <rect x="108" y="150" width="24" height="2.4" rx="1.2" fill="#ECE4FF" opacity="0.72"/>
        <rect x="112" y="157" width="16" height="2.2" rx="1.1" fill="#D4C7FF" opacity="0.54"/>
        <rect x="115" y="164" width="10" height="2" rx="1" fill="#C4B5FF" opacity="0.4"/>
        ${harborBoat}
        ${windowsSvg}
        ${reflSvg}`,
      breakout
    };
  }

  // 13. nightStreak — Moonlit Pine Ridge & Constellation (Round 2: stepped conifer tiers + 4-pt star diamonds!)
  function sceneNightStreak(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('ns_sky');

    const starCount = Math.min(7, 3 + idx);
    let constellPts = [];
    for (let i = 0; i < starCount; i++) {
      const a = lerp(Math.PI * 0.84, Math.PI * 0.16, i / (starCount - 1));
      const x = 120 + Math.cos(a) * 44;
      const y = 112 - Math.sin(a) * 42;
      constellPts.push([x, y]);
    }
    const lineD = constellPts.map((p, i) => `${i === 0 ? 'M' : 'L'} ${p[0].toFixed(1)} ${p[1].toFixed(1)}`).join(' ');
    const dotsSvg = constellPts.map(([x, y], i) => {
      const r = i === Math.floor(starCount / 2) ? 4.6 : 3;
      return `<polygon points="${x.toFixed(1)},${(y - r).toFixed(1)} ${(x + r * 0.65).toFixed(1)},${y.toFixed(1)} ${x.toFixed(1)},${(y + r).toFixed(1)} ${(x - r * 0.65).toFixed(1)},${y.toFixed(1)}" fill="#F5F0FF"/>`;
    }).join('');

    let breakout = '';
    if (st >= 3) {
      breakout = `
        <g>
          <path d="M 118 8 A 14 14 0 1 0 134 26 A 10.5 10.5 0 1 1 118 8 Z" fill="#EFE9FF"/>
          ${st === 4 ? `<path d="M 88 32 Q 120 12 152 32 C 138 24 102 24 88 32 Z" fill="#7AE8DC"/>` : ''}
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="34" x2="120" y2="176" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#110B29"/>
        <stop offset="56%" stop-color="#3F2778"/>
        <stop offset="100%" stop-color="#8D73E6"/>
      </linearGradient>`,
      inside: `
        <rect x="50" y="32" width="140" height="178" fill="url(#${skyId})"/>
        ${st >= 1 ? `<path d="M 52 96 Q 92 70 124 86 Q 152 100 188 74 L 188 89 Q 150 116 120 100 Q 88 84 52 108 Z" fill="#7AE8DC" opacity="${lerp(0.32, 0.58, t).toFixed(2)}"/>` : ''}
        <path d="${lineD}" fill="none" stroke="#DFD4FF" stroke-width="1.6" opacity="0.62"/>
        ${dotsSvg}
        <!-- Far misty pine ridge -->
        <path d="M 52 156 L 78 118 L 104 152 L 136 120 L 164 152 L 188 124 L 188 190 L 52 190 Z" fill="#23164D"/>
        <!-- Crisp stepped foreground conifer silhouettes -->
        <polygon points="120,98 134,124 126,124 140,148 131,148 146,174 94,174 109,148 100,148 114,124 106,124" fill="#120B2B"/>
        <polygon points="74,120 88,146 80,146 94,174 54,174 68,146 60,146" fill="#120B2B"/>
        <polygon points="166,122 180,148 172,148 186,174 146,174 160,148 152,148" fill="#120B2B"/>
        <rect x="52" y="168" width="136" height="42" fill="#0F0924"/>`,
      breakout
    };
  }

  // 14. highRecovery — The Sunlit Moss Gorge & Cascading Brook (Round 2 COMPLETE REDRAW: zero lightbulb/keyhole look!)
  function sceneHighRecovery(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('hr_sky');
    const poolId = uid('hr_pl');

    const skies = [
      ['#0B3B22', '#1C8047', '#8CE6A2'],
      ['#0A4A29', '#229B52', '#A8F2BA'],
      ['#0B542E', '#28B55B', '#C9FAD2'],
      ['#0C5E32', '#30D158', '#E5FFDE'],
      ['#0E6636', '#3EE065', '#F7FFE3']
    ][st];

    let breakout = '';
    if (st >= 3) {
      // Hand-cut layered botanical fronds with crisp dark outline edges breaking over the leaf crown!
      breakout = `
        <g>
          <path d="M 120 26 C 102 18 90 11 84 4 C 102 6 114 14 120 26 Z" fill="#30D158" stroke="#082414" stroke-width="1.6"/>
          <path d="M 120 26 C 138 18 150 11 156 4 C 138 6 126 14 120 26 Z" fill="#8BF5A4" stroke="#082414" stroke-width="1.6"/>
          ${st === 4 ? `<path d="M 120 24 C 115 13 117 5 120 1 C 123 5 125 13 120 24 Z" fill="#E8FFDE" stroke="#082414" stroke-width="1.4"/>` : ''}
        </g>`;
    }

    return {
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="34" x2="120" y2="152" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="${skies[0]}"/>
          <stop offset="56%" stop-color="${skies[1]}"/>
          <stop offset="100%" stop-color="${skies[2]}"/>
        </linearGradient>
        <linearGradient id="${poolId}" x1="120" y1="142" x2="120" y2="184" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#6BF0A8"/>
          <stop offset="100%" stop-color="#0E5E36"/>
        </linearGradient>`,
      inside: `
        <rect x="40" y="32" width="160" height="178" fill="url(#${skyId})"/>
        <!-- Soft off-center morning sun peeking through layered forest canopy -->
        <circle cx="144" cy="${Math.round(lerp(86, 70, t))}" r="${Math.round(lerp(13, 18, t))}" fill="#F6FFE2"/>
        <polygon points="140,66 160,72 94,164 68,164" fill="#F2FFE8" opacity="${lerp(0.16, 0.30, t).toFixed(2)}"/>
        <!-- Overarching left forest canopy bough (breaks symmetry!) -->
        <path d="M 42 54 Q 82 54 106 80 Q 76 86 42 96 Z" fill="#0A3B20"/>
        <!-- Layered asymmetrical terraced emerald moss cliffs -->
        <path d="M 42 104 Q 82 96 116 114 L 116 146 L 42 146 Z" fill="#136937"/>
        <path d="M 198 112 Q 158 102 126 124 L 126 164 L 198 164 Z" fill="#0E542D"/>
        <!-- Sinuous stepped crystal waterfall cascading diagonally between moss ledges! -->
        <path d="M 106 108 Q 124 114 122 132 Q 112 138 128 156 L 106 158 Q 96 142 104 128 Q 108 118 96 112 Z" fill="#D8FFEA"/>
        <path d="M 110 112 Q 118 118 116 132 Q 108 140 120 156" fill="none" stroke="#FFFFFF" stroke-width="3.2" stroke-linecap="round"/>
        <!-- Deep foreground moss banks framing tranquil spring pool -->
        <path d="M 42 134 Q 80 130 102 162 L 42 196 Z" fill="#082E1A"/>
        <path d="M 198 136 Q 160 132 138 162 L 198 196 Z" fill="#0A381F"/>
        <!-- Serene spring pool & gentle mint ripples -->
        <rect x="42" y="154" width="156" height="54" fill="url(#${poolId})"/>
        <path d="M 96 160 Q 118 156 140 160" fill="none" stroke="#ECFFF4" stroke-width="3" stroke-linecap="round"/>
        <path d="M 86 167 Q 118 163 148 167" fill="none" stroke="#B6FAD0" stroke-width="2" stroke-linecap="round" opacity="0.72"/>`,
      breakout
    };
  }

  // 15. daysWorn — The Coastal Lighthouse (Lugged Nautical Porthole)
  function sceneDaysWorn(idx, total) {
    const t = total > 1 ? idx / (total - 1) : 1;
    const st = getStage(idx, total);
    const skyId = uid('dw_sky');

    const skies = [
      ['#10376E', '#2175C9', '#82C8F5'],
      ['#0D2E63', '#1966BA', '#6EB8EE'],
      ['#0B2454', '#1652A3', '#5CA2DF'],
      ['#091B42', '#17408A', '#4D87CC'],
      ['#081433', '#18347A', '#4C79BD']
    ][st];

    const beamSpread = Math.round(lerp(18, 34, t));
    let breakout = '';
    if (st >= 3) {
      breakout = `
        <g>
          <polygon points="130,86 226,56 226,80" fill="#FFE082" opacity="0.72"/>
          <polygon points="110,86 14,62 14,82" fill="#FFE082" opacity="0.54"/>
          ${st === 4 ? `<circle cx="120" cy="86" r="6" fill="#FFF7D6"/>` : ''}
        </g>`;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="46" x2="120" y2="156" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="56%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="44" y="46" width="152" height="156" fill="url(#${skyId})"/>
        <polygon points="120,86 198,${86 - beamSpread} 198,${86 + beamSpread * 0.4}" fill="#FFE48F" opacity="0.38"/>
        ${st >= 2 ? `<polygon points="120,86 42,${86 - beamSpread * 0.85} 42,${86 + beamSpread * 0.35}" fill="#FFE48F" opacity="0.3"/>` : ''}
        <!-- Deep harbor sea & layered swells -->
        <rect x="44" y="144" width="152" height="60" fill="#0A2347"/>
        <path d="M 44 152 Q 82 145 120 152 Q 158 159 196 152 L 196 168 L 44 168 Z" fill="#0E386E"/>
        <path d="M 54 158 Q 86 153 118 158 Q 150 163 186 158" fill="none" stroke="#68CAFF" stroke-width="2.4" opacity="0.65"/>
        <!-- Rocky headland, keeper cottage & striped lighthouse -->
        <path d="M 76 152 Q 120 126 164 152 L 164 174 L 76 174 Z" fill="#132B4D"/>
        <rect x="96" y="132" width="14" height="11" fill="#DCE8F5"/>
        <polygon points="94,132 103,125 112,132" fill="#0A5ED4"/>
        <rect x="101" y="136" width="3.5" height="4.5" fill="#FFD86B"/>
        <polygon points="110,144 130,144 126,90 114,90" fill="#F5F8FC"/>
        <polygon points="112,126 128,126 127,114 113,114" fill="#0A84FF"/>
        <polygon points="113.5,104 126.5,104 126,96 114,96" fill="#0A84FF"/>
        <rect x="113" y="81" width="14" height="10" rx="2" fill="#FFD86B"/>
        <path d="M 111 82 Q 120 71 129 82 Z" fill="#0D2545"/>`,
      breakout
    };
  }

  // =========================================================================
  // 9 SPECIAL DAY ONE-OFF MINIATURE PRINTS — ROUND 2 MAJOR REDRAWS!
  // =========================================================================
  function buildSpecialScene(specialId) {
    const g1 = uid('sp1');
    const g2 = uid('sp2');

    switch (specialId) {
      case 'earlyBird': // ROUND 2 REDRAW: Tall Dawn Arch, blazing coral-gold sunrise + crisp banking swallow INSIDE the bright sunrise sky + golden dawn cloud rays breaking out!
        return {
          theme: 'canyon', stage: 3,
          defs: `<linearGradient id="${g1}" x1="120" y1="36" x2="120" y2="196" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#1E2554"/>
            <stop offset="42%" stop-color="#DF552B"/>
            <stop offset="76%" stop-color="#FFAC33"/>
            <stop offset="100%" stop-color="#FFF2BD"/>
          </linearGradient>`,
          inside: `
            <rect x="34" y="34" width="172" height="180" fill="url(#${g1})"/>
            <!-- Luminous rising morning sun high enough to silhouette the swallow crisply! -->
            <circle cx="120" cy="126" r="44" fill="#FFDD75"/>
            <circle cx="120" cy="126" r="30" fill="#FFF7D6"/>
            <!-- Crisp banking swallow flying right across the bright sunrise disc (15:1 contrast!) -->
            <path d="M 100 106 C 110 92 128 84 148 78 C 136 90 128 99 121 106 C 132 108 140 112 146 118 C 132 116 121 115 112 119 C 102 115 92 116 84 122 C 90 113 95 108 100 106 Z" fill="#1A1838"/>
            <!-- Layered silhouetted dawn hills -->
            <path d="M 34 156 Q 82 128 128 152 Q 168 130 206 154 L 206 210 L 34 210 Z" fill="#4A213C"/>
            <path d="M 34 178 Q 92 154 152 176 Q 182 164 206 174 L 206 210 L 34 210 Z" fill="#1D1633"/>
            <!-- Sunlit morning river ribbon in the dark valley -->
            <path d="M 86 206 Q 124 186 118 164" fill="none" stroke="#FFD670" stroke-width="4" stroke-linecap="round"/>`,
          breakout: `
            <g>
              <!-- Bright warm golden sunrise rays crowning cleanly above the dawn arch (pops on BOTH black and white!) -->
              <path d="M 98 36 A 22 22 0 0 1 142 36 Z" fill="#FFB22E" stroke="#281108" stroke-width="1.8" stroke-linejoin="round"/>
              <path d="M 107 36 A 13 13 0 0 1 133 36 Z" fill="#FFF3C4"/>
              <line x1="120" y1="6" x2="120" y2="16" stroke="#FFAA2E" stroke-width="3.2" stroke-linecap="round"/>
              <line x1="94" y1="14" x2="100" y2="22" stroke="#F08A24" stroke-width="2.8" stroke-linecap="round"/>
              <line x1="146" y1="14" x2="140" y2="22" stroke="#F08A24" stroke-width="2.8" stroke-linecap="round"/>
            </g>`
        };

      case 'longNight': // ROUND 2 REDRAW: Serene moonlit midnight fjord with gentle asymmetric cloud drifting across lower moon (no pointy ears!)
        return {
          theme: 'sleep', stage: 4,
          defs: `<linearGradient id="${g1}" x1="120" y1="34" x2="120" y2="206" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#0D0924"/>
            <stop offset="56%" stop-color="#352578"/>
            <stop offset="100%" stop-color="#8A72E0"/>
          </linearGradient>`,
          inside: `
            <rect x="40" y="34" width="160" height="176" fill="url(#${g1})"/>
            <circle cx="80" cy="64" r="1.8" fill="#F2ECFF" opacity="0.85"/>
            <circle cx="158" cy="58" r="1.6" fill="#F2ECFF" opacity="0.8"/>
            <circle cx="170" cy="80" r="1.4" fill="#FFE6A3" opacity="0.85"/>
            <!-- Huge luminous sleep moon cradled between fjord peaks -->
            <circle cx="120" cy="102" r="46" fill="#C9BAFF" opacity="0.18"/>
            <circle cx="120" cy="102" r="33" fill="#F5F0FF"/>
            <!-- Gentle drifting cloud band crossing lower moon -->
            <path d="M 62 114 Q 88 104 114 114 L 138 114 Q 146 114 146 120 L 62 120 Z" fill="#6852BA" opacity="0.72"/>
            <!-- Fjord peaks cradling the still cove -->
            <path d="M 40 156 L 86 116 L 122 146 L 158 112 L 200 156 L 200 208 L 40 208 Z" fill="#19123B"/>
            <!-- Glassy midnight water & moon reflection -->
            <rect x="40" y="156" width="160" height="54" fill="#100A29"/>
            <rect x="94" y="164" width="52" height="4" rx="2" fill="#ECE6FF" opacity="0.76"/>
            <rect x="102" y="174" width="36" height="3.2" rx="1.6" fill="#CFC2FF" opacity="0.58"/>
            <rect x="110" y="184" width="20" height="2.6" rx="1.3" fill="#B5A3FF" opacity="0.42"/>`,
          breakout: `
            <g>
              <!-- Crisp delicate constellation star glints crowning the oval alcove -->
              <path d="M 120 4 L 122.4 10.5 L 129 13 L 122.4 15.5 L 120 22 L 117.6 15.5 L 111 13 L 117.6 10.5 Z" fill="#EFE9FF" stroke="#24194F" stroke-width="1"/>
              <circle cx="98" cy="18" r="2.3" fill="#C4B5FF" stroke="#24194F" stroke-width="0.9"/>
              <circle cx="144" cy="18" r="2.3" fill="#FFE6A3" stroke="#24194F" stroke-width="0.9"/>
            </g>`
        };

      case 'fullyCharged': // ROUND 2 REDRAW: Sunlit Emerald Highland Clearing & Layered Cascades (zero lightbulb/bowling-pin look!)
        return {
          theme: 'recovery', stage: 4,
          defs: `<linearGradient id="${g1}" x1="120" y1="34" x2="120" y2="206" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#094A27"/>
            <stop offset="48%" stop-color="#28BD56"/>
            <stop offset="100%" stop-color="#D7FFCE"/>
          </linearGradient>`,
          inside: `
            <rect x="44" y="32" width="152" height="178" fill="url(#${g1})"/>
            <!-- Off-center sunlit sky clearing & angled shafts -->
            <circle cx="92" cy="76" r="19" fill="#F8FFE3"/>
            <polygon points="88,76 108,74 166,184 134,184" fill="#F5FFE8" opacity="0.24"/>
            <polygon points="82,82 96,80 120,188 94,188" fill="#F5FFE8" opacity="0.18"/>
            <!-- Terraced highland emerald mountains & lush pine banks -->
            <path d="M 44 136 Q 82 104 128 134 Q 160 112 196 132 L 196 170 L 44 170 Z" fill="#12753D"/>
            <path d="M 44 152 Q 86 136 118 164 L 44 206 Z" fill="#083B1F"/>
            <path d="M 196 146 Q 154 134 124 166 L 196 206 Z" fill="#0A4A26"/>
            <!-- Winding bright spring cascade curving organically forward into crystal pool -->
            <path d="M 134 124 C 118 134 126 148 110 164 C 98 176 118 188 124 206 L 94 206 C 90 184 82 172 96 158 C 112 142 106 132 122 122 Z" fill="#C4FFD8"/>
            <path d="M 128 126 C 114 136 120 148 106 164 C 98 174 108 184 114 198" fill="none" stroke="#FFFFFF" stroke-width="3.2" stroke-linecap="round"/>
            <ellipse cx="118" cy="192" rx="34" ry="8" fill="#8BF5AE" opacity="0.56"/>`,
          breakout: `
            <g>
              <path d="M 120 26 C 100 16 86 10 80 4 C 98 6 112 14 120 26 Z" fill="#30D158" stroke="#082414" stroke-width="1.5"/>
              <path d="M 120 26 C 140 16 154 10 160 4 C 142 6 128 14 120 26 Z" fill="#8BF5A4" stroke="#082414" stroke-width="1.5"/>
              <path d="M 120 24 L 123 10 L 120 2 L 117 10 Z" fill="#F4FFE8"/>
            </g>`
        };

      case 'allInOneDay': // Tri-realm harmony: blue peak, orange canyon sun, violet lit bay!
        return {
          theme: 'brass', stage: 4,
          defs: `<linearGradient id="${g1}" x1="40" y1="100" x2="200" y2="100" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#0A84FF"/>
            <stop offset="48%" stop-color="#FF9F0A"/>
            <stop offset="100%" stop-color="#6B4FD6"/>
          </linearGradient>`,
          inside: `
            <rect x="34" y="30" width="172" height="180" fill="url(#${g1})"/>
            <circle cx="120" cy="80" r="22" fill="#FFF0B8"/>
            <path d="M 168 84 A 11 11 0 1 0 182 98 A 8 8 0 1 1 168 84 Z" fill="#F2ECFF"/>
            <polygon points="36,166 76,104 114,166" fill="#0B3B8C"/>
            <polygon points="76,104 86,120 76,116 66,120" fill="#EDF6FF"/>
            <polygon points="84,174 122,126 160,174" fill="#C94E18"/>
            <path d="M 140 166 Q 172 132 204 156 L 204 176 L 140 176 Z" fill="#1C1445"/>
            <rect x="164" y="156" width="4.5" height="5.5" rx="0.8" fill="#FFD670"/>
            <rect x="174" y="158" width="4.5" height="5.5" rx="0.8" fill="#FFD670"/>
            <rect x="184" y="155" width="4.5" height="5.5" rx="0.8" fill="#FFD670"/>
            <rect x="36" y="168" width="168" height="42" fill="#121830"/>
            <path d="M 60 198 Q 120 174 184 188" fill="none" stroke="#FFE194" stroke-width="3.6" stroke-linecap="round"/>`,
          breakout: `
            <g>
              <polygon points="104,34 120,10 136,34" fill="#FFE082"/>
              <polygon points="111,34 120,18 129,34" fill="#FFF8DC"/>
            </g>`
        };

      case 'longHaul': // Endless canyon switchback under burning afternoon sun
        return {
          theme: 'canyon', stage: 4,
          defs: `<linearGradient id="${g1}" x1="120" y1="30" x2="120" y2="206" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#361420"/>
            <stop offset="50%" stop-color="#C9441A"/>
            <stop offset="100%" stop-color="#FFBE55"/>
          </linearGradient>`,
          inside: `
            <rect x="46" y="30" width="148" height="180" fill="url(#${g1})"/>
            <circle cx="120" cy="76" r="24" fill="#FFE899"/>
            <polygon points="48,108 102,126 96,208 48,208" fill="#6E2212"/>
            <polygon points="192,108 138,126 144,208 192,208" fill="#8C2E14"/>
            <polygon points="48,144 96,158 84,208 48,208" fill="#3B120A"/>
            <polygon points="192,144 144,158 156,208 192,208" fill="#4A160B"/>
            <path d="M 104 206 C 146 190 144 176 112 164 C 86 154 96 140 124 130 C 138 124 128 116 120 110" fill="none" stroke="#FFF0C4" stroke-width="5.5" stroke-linecap="round"/>`,
          breakout: `
            <g>
              <polygon points="94,32 120,8 146,32" fill="#B83B1A"/>
              <polygon points="120,8 146,32 120,32" fill="#FF9F2E"/>
            </g>`
        };

      case 'twoSports': // Twin-bay diptych: left cresting ocean wave, right sunlit canyon spire + gilded diptych finial!
        return {
          theme: 'alpine', stage: 3,
          defs: `
            <linearGradient id="${g1}" x1="78" y1="54" x2="78" y2="174" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stop-color="#0A3B8C"/>
              <stop offset="100%" stop-color="#5CD2FF"/>
            </linearGradient>
            <linearGradient id="${g2}" x1="162" y1="54" x2="162" y2="174" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stop-color="#8C2C1A"/>
              <stop offset="100%" stop-color="#FFC257"/>
            </linearGradient>`,
          inside: `
            <rect x="38" y="50" width="82" height="158" fill="url(#${g1})"/>
            <circle cx="72" cy="86" r="11" fill="#E8FAFF" opacity="0.9"/>
            <path d="M 38 148 C 56 110 88 106 112 128 C 100 124 90 130 94 142 L 120 144 L 120 208 L 38 208 Z" fill="#0A66E0"/>
            <path d="M 46 138 C 64 112 88 110 108 126 C 90 118 68 122 46 138 Z" fill="#E8FAFF"/>
            <rect x="120" y="50" width="82" height="158" fill="url(#${g2})"/>
            <circle cx="166" cy="84" r="14" fill="#FFF0B8"/>
            <polygon points="120,164 162,100 204,164 204,208 120,208" fill="#C44818"/>
            <polygon points="162,100 204,164 162,164" fill="#7D2710"/>
            <path d="M 134 164 Q 154 146 158 130" fill="none" stroke="#FFE08A" stroke-width="3.6" stroke-linecap="round"/>
            <!-- Center architectural mullion pillar & connecting coastal trail -->
            <rect x="116" y="76" width="8" height="92" fill="#182236"/>
            <rect x="38" y="166" width="164" height="42" fill="#131B2E"/>
            <path d="M 52 186 Q 120 166 188 186" fill="none" stroke="#FFE08A" stroke-width="4" stroke-linecap="round"/>`,
          breakout: `
            <g>
              <polygon points="120,56 127,69 120,82 113,69" fill="#FFE08A" stroke="#182236" stroke-width="1.8" stroke-linejoin="round"/>
            </g>`
        };

      case 'activeWeekend': // ROUND 2 COMPLETE REDRAW: Serene sunny coastal headland & twin weekend sailboats (ZERO cartoon face!)
        return {
          theme: 'ocean', stage: 4,
          defs: `<linearGradient id="${g1}" x1="120" y1="36" x2="120" y2="146" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#0A4AA6"/>
            <stop offset="56%" stop-color="#2298FF"/>
            <stop offset="100%" stop-color="#FFF0C4"/>
          </linearGradient>`,
          inside: `
            <rect x="34" y="34" width="172" height="176" fill="url(#${g1})"/>
            <!-- Single radiant weekend morning sun on the upper-left -->
            <circle cx="80" cy="82" r="21" fill="#FFD96B"/>
            <circle cx="80" cy="82" r="13" fill="#FFF7D6"/>
            <!-- Soft drifting coastal cloud on right -->
            <path d="M 134 78 Q 158 68 184 78 Q 162 84 134 83 Z" fill="#FFFFFF" opacity="0.58"/>
            <!-- Distant golden bluff (Saturday headland) -->
            <path d="M 118 134 Q 156 100 204 118 L 204 148 L 118 148 Z" fill="#22A856"/>
            <!-- Vivid sunlit coastal sea -->
            <rect x="34" y="136" width="172" height="74" fill="#0B5ED4"/>
            <path d="M 42 152 Q 86 146 130 152 Q 164 156 196 150" fill="none" stroke="#6ED6FF" stroke-width="2.4" opacity="0.65"/>
            <!-- Twin staggered coastal sailboats (Saturday & Sunday out on the water!) -->
            <polygon points="104,114 118,142 104,142" fill="#FFFFFF"/>
            <polygon points="102,122 92,142 102,142" fill="#D4F2FF"/>
            <path d="M 90 144 L 120 144 L 115 150 L 95 150 Z" fill="#10294D"/>
            <polygon points="146,124 155,142 146,142" fill="#FFE6A3"/>
            <path d="M 139 144 L 157 144 L 154 148 L 142 148 Z" fill="#10294D"/>
            <!-- Foreground lush emerald meadow hill sweeping across bottom left -->
            <path d="M 34 154 Q 94 142 148 182 L 198 172 L 198 210 L 34 210 Z" fill="#1B8F48"/>
            <path d="M 52 198 Q 92 174 128 184" fill="none" stroke="#FFE08A" stroke-width="3.4" stroke-linecap="round"/>`,
          breakout: `
            <g>
              <!-- Crisp sunlit coastal gull crowning the upper veranda arch -->
              <path d="M 140 31 Q 151 20 162 28 Q 173 19 184 29" fill="none" stroke="#102C4F" stroke-width="5.2" stroke-linecap="round" stroke-linejoin="round"/>
              <path d="M 140 31 Q 151 20 162 28 Q 173 19 184 29" fill="none" stroke="#FFF4D1" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/>
            </g>`
        };

      case 'comeback': // Fresh living mountain shoot breaking out of cleft dark basalt into sunrise!
        return {
          theme: 'recovery', stage: 3,
          defs: `<linearGradient id="${g1}" x1="120" y1="40" x2="120" y2="180" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#1E2433"/>
            <stop offset="56%" stop-color="#D97426"/>
            <stop offset="100%" stop-color="#FFE699"/>
          </linearGradient>`,
          inside: `
            <rect x="46" y="40" width="148" height="172" fill="url(#${g1})"/>
            <circle cx="120" cy="134" r="32" fill="#FFF0B8"/>
            <polygon points="48,96 106,142 98,208 48,208" fill="#1C2029"/>
            <polygon points="192,96 134,142 142,208 192,208" fill="#272D3B"/>
            <path d="M 120 206 L 120 62" stroke="#22A852" stroke-width="6.5" stroke-linecap="round"/>
            <path d="M 120 146 C 98 138 88 124 88 110 C 104 114 116 126 120 146 Z" fill="#30D158"/>
            <path d="M 120 128 C 142 120 152 106 152 92 C 136 96 124 108 120 128 Z" fill="#7BF29A"/>`,
          breakout: `
            <g>
              <path d="M 120 62 L 120 14" stroke="#30D158" stroke-width="5.5" stroke-linecap="round"/>
              <path d="M 120 44 C 100 32 94 18 98 8 C 110 14 118 26 120 44 Z" fill="#30D158" stroke="#082414" stroke-width="1.4"/>
              <path d="M 120 40 C 140 28 146 14 142 4 C 130 10 122 22 120 40 Z" fill="#9AF7AE" stroke="#082414" stroke-width="1.4"/>
            </g>`
        };

      case 'newYear': // ROUND 2 REDRAW: Midnight Alpine Snow Peak & Vermilion Torii Shrine Gate (zero Christmas-tree look!)
      default:
        return {
          theme: 'alpine', stage: 4,
          defs: `<linearGradient id="${g1}" x1="120" y1="40" x2="120" y2="196" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stop-color="#09132E"/>
            <stop offset="56%" stop-color="#19428A"/>
            <stop offset="100%" stop-color="#80C4F5"/>
          </linearGradient>`,
          inside: `
            <rect x="48" y="38" width="144" height="172" fill="url(#${g1})"/>
            <!-- Luminous New Year sunrise / crescent glow behind majestic snowy peak -->
            <circle cx="120" cy="116" r="30" fill="#FFE08A"/>
            <!-- Graceful broad Fuji-like winter peak -->
            <path d="M 48 176 Q 94 142 114 98 L 126 98 Q 146 142 192 176 L 192 208 L 48 208 Z" fill="#17448F"/>
            <path d="M 98 128 Q 110 112 114 98 L 126 98 Q 130 112 142 128 L 130 122 L 120 132 L 110 122 Z" fill="#F2F8FF"/>
            <!-- Snow-covered foreground sanctuary ridge -->
            <path d="M 48 168 Q 120 152 192 168 L 192 208 L 48 208 Z" fill="#E3F0FF"/>
            <!-- Crisp vermilion winter shrine torii gate standing on the snowy ridge -->
            <path d="M 94 148 Q 120 142 146 148 L 144 154 Q 120 149 96 154 Z" fill="#FF512E"/>
            <rect x="102" y="152" width="6" height="24" fill="#E03B1E"/>
            <rect x="132" y="152" width="6" height="24" fill="#E03B1E"/>
            <rect x="98" y="158" width="44" height="4.5" fill="#FF512E"/>`,
          breakout: `
            <g>
              <path d="M 120 2 L 123 11 L 132 14 L 123 17 L 120 26 L 117 17 L 108 14 L 117 11 Z" fill="#FFE082"/>
              <path d="M 66 24 L 68 30 L 74 32 L 68 34 L 66 40 L 64 34 L 58 32 L 64 30 Z" fill="#FF734D"/>
              <path d="M 174 24 L 176 30 L 182 32 L 176 34 L 174 40 L 172 34 L 166 32 L 172 30 Z" fill="#E8F4FF"/>
            </g>`
        };
    }
  }

  // =========================================================================
  // UNEARNED STATE FOR THE 9 SPECIAL DAYS (before dawn, slate frame, one spark)
  // =========================================================================
  function buildUnearnedSpecialScene(specialId) {
    const skyId = uid('usp_sky');
    let contour = '';
    let spark = '';

    switch (specialId) {
      case 'earlyBird':
        contour = `
          <path d="M 34 156 Q 82 128 128 152 Q 168 130 206 154 L 206 210 L 34 210 Z" fill="#272E40"/>
          <path d="M 34 178 Q 92 154 152 176 Q 182 164 206 174 L 206 210 L 34 210 Z" fill="#1A202E"/>
          <path d="M 86 206 Q 124 186 118 166" fill="none" stroke="#394359" stroke-width="3.6" stroke-linecap="round"/>`;
        spark = `<path d="M 111 143 A 9 9 0 0 1 129 143 Z" fill="#FF9830"/>`;
        break;
      case 'longNight':
        contour = `
          <circle cx="120" cy="102" r="28" fill="#242A3D" opacity="0.72"/>
          <path d="M 40 156 L 86 116 L 122 146 L 158 112 L 200 156 L 200 208 L 40 208 Z" fill="#252B3E"/>
          <rect x="40" y="156" width="160" height="54" fill="#161B29"/>
          <rect x="104" y="168" width="32" height="2.6" rx="1.3" fill="#3B445E"/>`;
        spark = `<path d="M 120 92 L 122.4 98 L 128.4 100.4 L 122.4 102.8 L 120 108.8 L 117.6 102.8 L 111.6 100.4 L 117.6 98 Z" fill="#B49CFF"/>`;
        break;
      case 'fullyCharged':
        contour = `
          <path d="M 44 136 Q 82 104 128 134 Q 160 112 196 132 L 196 170 L 44 170 Z" fill="#243134"/>
          <path d="M 44 152 Q 86 136 118 164 L 44 206 Z" fill="#1A2428"/>
          <path d="M 196 146 Q 154 134 124 166 L 196 206 Z" fill="#1D282C"/>
          <path d="M 128 128 C 114 138 120 150 106 166 C 98 176 108 186 114 198" fill="none" stroke="#364A4D" stroke-width="4.4" stroke-linecap="round"/>`;
        spark = `<circle cx="128" cy="124" r="5" fill="#3CE068"/>`;
        break;
      case 'allInOneDay':
        contour = `
          <polygon points="36,166 76,108 114,166" fill="#262F42"/>
          <polygon points="84,174 122,128 160,174" fill="#2D3447"/>
          <path d="M 140 166 Q 172 134 204 156 L 204 176 L 140 176 Z" fill="#212738"/>
          <rect x="36" y="168" width="168" height="42" fill="#161B29"/>`;
        spark = `<polygon points="120,76 124.5,83 120,90 115.5,83" fill="#FFD466"/>`;
        break;
      case 'longHaul':
        contour = `
          <polygon points="48,108 102,126 96,208 48,208" fill="#282E3E"/>
          <polygon points="192,108 138,126 144,208 192,208" fill="#2E3446"/>
          <polygon points="48,144 96,158 84,208 48,208" fill="#1B202D"/>
          <polygon points="192,144 144,158 156,208 192,208" fill="#1F2433"/>
          <path d="M 104 204 C 144 188 142 174 112 162 C 88 152 98 138 122 128" fill="none" stroke="#424C63" stroke-width="4.2" stroke-linecap="round"/>`;
        spark = `<circle cx="120" cy="108" r="5" fill="#FF852E"/>`;
        break;
      case 'twoSports':
        contour = `
          <path d="M 38 150 C 58 116 88 114 116 134 L 116 172 L 38 172 Z" fill="#252F42"/>
          <polygon points="124,166 162,106 204,166 204,174 124,174" fill="#2A3142"/>
          <rect x="116" y="76" width="8" height="92" fill="#1A202E"/>
          <rect x="38" y="166" width="164" height="42" fill="#161C29"/>`;
        spark = `<polygon points="120,90 125,97 120,104 115,97" fill="#3FA8FF"/>`;
        break;
      case 'activeWeekend':
        contour = `
          <path d="M 118 136 Q 156 106 204 122 L 204 148 L 118 148 Z" fill="#273142"/>
          <rect x="34" y="138" width="172" height="72" fill="#192030"/>
          <polygon points="104,118 116,142 104,142" fill="#374259"/>
          <path d="M 34 156 Q 94 144 148 182 L 198 172 L 198 210 L 34 210 Z" fill="#222B3B"/>`;
        spark = `<circle cx="82" cy="86" r="5.2" fill="#3CD4F0"/>`;
        break;
      case 'comeback':
        contour = `
          <polygon points="48,98 106,144 98,208 48,208" fill="#242A39"/>
          <polygon points="192,98 134,144 142,208 192,208" fill="#2B3244"/>
          <path d="M 120 206 L 120 130" stroke="#364A4B" stroke-width="4.2" stroke-linecap="round"/>`;
        spark = `<path d="M 120 112 C 127 118 127 127 120 132 C 113 127 113 118 120 112 Z" fill="#3CE068"/>`;
        break;
      case 'newYear':
      default:
        contour = `
          <path d="M 48 176 Q 94 142 114 100 L 126 100 Q 146 142 192 176 L 192 208 L 48 208 Z" fill="#263044"/>
          <path d="M 48 170 Q 120 156 192 170 L 192 208 L 48 208 Z" fill="#1B2233"/>
          <path d="M 96 150 Q 120 145 144 150 L 142 155 Q 120 151 98 155 Z" fill="#39445E"/>
          <rect x="103" y="153" width="5.5" height="22" fill="#313B52"/>
          <rect x="131.5" y="153" width="5.5" height="22" fill="#313B52"/>`;
        spark = `<circle cx="120" cy="160" r="4.8" fill="#FF5A36"/>`;
        break;
    }

    return {
      defs: `<linearGradient id="${skyId}" x1="120" y1="30" x2="120" y2="206" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#1C212E"/>
        <stop offset="65%" stop-color="#161B26"/>
        <stop offset="100%" stop-color="#11151E"/>
      </linearGradient>`,
      inside: `
        <rect x="16" y="16" width="208" height="208" fill="url(#${skyId})"/>
        <circle cx="80" cy="70" r="1.5" fill="#5D6782" opacity="0.55"/>
        <circle cx="162" cy="64" r="1.4" fill="#5D6782" opacity="0.5"/>
        ${contour}
        ${spark}`,
      breakout: ''
    };
  }

  // =========================================================================
  // DISPATCHER & MOUNT
  // =========================================================================
  const FAMILY_BUILDERS = {
    dailySteps:      { theme: 'alpine',   fn: sceneDailySteps },
    lifetimeSteps:   { theme: 'alpine',   fn: sceneLifetimeSteps },
    stepStreak:      { theme: 'forge',    fn: sceneStepStreak },
    weeksReached:    { theme: 'ocean',    fn: sceneWeeksReached },
    workouts:        { theme: 'canyon',   fn: sceneWorkouts },
    trainingWeeks:   { theme: 'canyon',   fn: sceneTrainingWeeks },
    trainingHours:   { theme: 'canyon',   fn: sceneTrainingHours },
    distance:        { theme: 'brass',    fn: sceneDistance },
    sports:          { theme: 'alpine',   fn: sceneSports },
    weightLifted:    { theme: 'forge',    fn: sceneWeightLifted },
    strengthRecords: { theme: 'forge',    fn: sceneStrengthRecords },
    goodNights:      { theme: 'sleep',    fn: sceneGoodNights },
    nightStreak:     { theme: 'sleep',    fn: sceneNightStreak },
    highRecovery:    { theme: 'recovery', fn: sceneHighRecovery },
    daysWorn:        { theme: 'brass',    fn: sceneDaysWorn }
  };

  function renderFamilyMedal(familyId, levelIdx, { earned = true, size = 112 } = {}) {
    if (familyId === 'specialDays') {
      return renderSpecialMedal('earlyBird', { earned, size });
    }
    const fam = FAMILIES.find(f => f.id === familyId);
    const total = fam.levels.length;
    const idx = Math.min(total - 1, Math.max(0, levelIdx));
    const label = fam.levels[idx];
    const cfg = FAMILY_BUILDERS[familyId];
    const stage = getStage(idx, total);

    return composeMedal({
      shapeKey: fam.shape,
      themeKey: cfg.theme,
      stage,
      label,
      earned,
      special: false,
      size,
      sceneFn: () => earned ? cfg.fn(idx, total) : buildUnearnedScene(familyId)
    });
  }

  function renderSpecialMedal(specialId, { earned = true, size = 112 } = {}) {
    const sp = SPECIAL_DAYS.find(s => s.id === specialId);
    const built = earned ? buildSpecialScene(specialId) : null;
    return composeMedal({
      shapeKey: sp.shape,
      themeKey: built ? built.theme : 'unearned',
      stage: built ? built.stage : 0,
      label: '',
      earned,
      special: true,
      size,
      sceneFn: () => earned ? built : buildUnearnedSpecialScene(specialId)
    });
  }

  const api = { FAMILIES, SPECIAL_DAYS, SHAPES, renderFamilyMedal, renderSpecialMedal };
  if (typeof module !== 'undefined') module.exports = api; else window.BadgeArt = api;
})();
