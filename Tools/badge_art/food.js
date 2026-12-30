// The 16 Food badges of Rhova: windowed miniature landscapes built from shared parts.
// Self-contained; no dependencies; runs in a browser page and in Node.
(() => {
  'use strict';

  let UID_COUNTER = 0;
  function uid(prefix) {
    UID_COUNTER += 1;
    return `${prefix}_${UID_COUNTER}`;
  }

  // =========================================================================
  // 16 FOOD BADGES METADATA
  // =========================================================================
  const FOOD = [
    { id: 'firstFullWeek',       name: 'First full week',   sub: 'Every day of a week logged',       group: 'journey', shape: 'cottageArch' },
    { id: 'days30',              name: '30 days logged',    sub: 'A month of keeping track',         group: 'journey', shape: 'greenhouseGable' },
    { id: 'days100',             name: '100 days logged',   sub: 'A full season logged',             group: 'journey', shape: 'greenhouseGable' },
    { id: 'goodWeek',            name: 'Good week',         sub: 'A week of very good eating',       group: 'journey', shape: 'marketCanopy' },
    { id: 'goodMonth',           name: 'Good month',        sub: 'A month of very good eating',      group: 'journey', shape: 'marketCanopy' },

    { id: 'habit-vegetables',    name: 'Vegetables',        sub: '4 weeks · terraced greens',        group: 'nourish', shape: 'gardenTrellis' },
    { id: 'habit-fruit',         name: 'Fruit',             sub: '4 weeks · sunlit orchard',         group: 'nourish', shape: 'orchardRoundel' },
    { id: 'habit-wholeGrains',   name: 'Whole grains',      sub: '4 weeks · golden wheat valley',    group: 'nourish', shape: 'windmillArch' },
    { id: 'habit-nutsLegumes',   name: 'Nuts & legumes',    sub: '4 weeks · autumn grove',           group: 'nourish', shape: 'hearthKeystone' },
    { id: 'habit-fishOmega3',    name: 'Fish & omega-3',    sub: '4 weeks · morning fishing cove',   group: 'nourish', shape: 'harborPorthole' },

    { id: 'habit-freeSugar',     name: 'Low free sugar',    sub: '4 weeks · clear mountain spring',  group: 'clear',   shape: 'springDrop' },
    { id: 'habit-satFat',        name: 'Low saturated fat', sub: '4 weeks · sunlit olive grove',     group: 'clear',   shape: 'oliveVault' },
    { id: 'habit-sodium',        name: 'Low sodium',        sub: '4 weeks · calm sea & salt pans',   group: 'clear',   shape: 'tideHorizon' },
    { id: 'habit-redMeat',       name: 'Low red meat',      sub: '4 weeks · herb & clover meadow',   group: 'clear',   shape: 'meadowClover' },
    { id: 'habit-processedMeat', name: 'Low processed meat',sub: '4 weeks · fresh harvest table',    group: 'clear',   shape: 'farmhouseShuttered' },
    { id: 'habit-alcohol',       name: 'Low alcohol',       sub: '4 weeks · evening water terrace',  group: 'clear',   shape: 'terracePergola' }
  ];

  // =========================================================================
  // WINDOW SILHOUETTE ARCHITECTURE (Round 2 refined proportions)
  // =========================================================================
  const SHAPES = {
    cottageArch: {
      outer: 'M 40 202 L 40 104 A 80 76 0 0 1 200 104 L 200 202 L 212 206 L 212 218 Q 212 222 204 222 L 36 222 Q 28 222 28 218 L 28 206 Z',
      inner: 'M 52 202 L 52 104 A 68 64 0 0 1 188 104 L 188 202 Q 188 206 183 206 L 57 206 Q 52 206 52 202 Z'
    },
    greenhouseGable: {
      outer: 'M 104 26 L 136 26 L 140 38 L 212 88 L 212 100 L 198 105 L 198 208 Q 198 220 186 220 L 54 220 Q 42 220 42 208 L 42 105 L 28 100 L 28 88 L 100 38 Z',
      inner: 'M 109 40 L 131 40 L 134 50 L 194 92 L 194 97 L 186 101 L 186 203 Q 186 208 180 208 L 60 208 Q 54 208 54 203 L 54 101 L 46 97 L 46 92 L 106 50 Z'
    },
    marketCanopy: {
      outer: 'M 50 36 Q 120 20 190 36 L 216 84 Q 218 96 204 98 L 196 98 L 196 208 Q 196 220 184 220 L 56 220 Q 44 220 44 208 L 44 98 L 36 98 Q 22 96 24 84 Z',
      inner: 'M 58 50 Q 120 36 182 50 L 198 84 L 184 88 L 184 204 Q 184 208 179 208 L 61 208 Q 56 208 56 204 L 56 88 L 42 84 Z'
    },
    gardenTrellis: {
      outer: 'M 120 22 C 134 44 198 56 198 118 L 198 208 Q 198 220 186 220 L 54 220 Q 42 220 42 208 L 42 118 C 42 56 106 44 120 22 Z',
      inner: 'M 120 38 C 132 56 185 67 185 120 L 185 203 Q 185 208 180 208 L 60 208 Q 55 208 55 203 L 55 120 C 55 67 108 56 120 38 Z'
    },
    orchardRoundel: {
      outer: 'M 106 24 L 134 24 L 137 34 C 187 45 212 88 208 138 C 204 188 172 220 120 220 C 68 220 36 188 32 138 C 28 88 53 45 103 34 Z',
      inner: 'M 120 43 C 169 47 196 88 193 136 C 190 180 163 206 120 206 C 77 206 50 180 47 136 C 44 88 71 47 120 43 Z'
    },
    windmillArch: {
      outer: 'M 72 28 L 168 28 L 174 44 L 182 48 L 204 206 Q 206 218 192 218 L 48 218 Q 34 218 36 206 L 58 48 L 66 44 Z',
      inner: 'M 78 42 L 162 42 L 166 54 L 170 56 L 189 202 Q 190 206 184 206 L 56 206 Q 50 206 51 202 L 70 56 L 74 54 Z'
    },
    hearthKeystone: {
      outer: 'M 76 28 L 164 28 L 208 72 L 208 176 L 168 218 L 72 218 L 32 176 L 32 72 Z',
      inner: 'M 82 41 L 158 41 L 195 78 L 195 170 L 162 205 L 78 205 L 45 170 L 45 78 Z'
    },
    harborPorthole: {
      outer: 'M 120 28 C 170 28 196 60 196 98 C 214 114 216 144 200 166 L 194 206 Q 192 218 178 218 L 62 218 Q 48 218 46 206 L 40 166 C 24 144 26 114 44 98 C 44 60 70 28 120 28 Z',
      inner: 'M 120 41 C 162 41 183 68 183 102 C 199 116 200 142 186 160 L 181 201 Q 180 206 174 206 L 66 206 Q 60 206 59 201 L 54 160 C 40 142 41 116 57 102 C 57 68 78 41 120 41 Z'
    },
    springDrop: {
      outer: 'M 120 24 C 166 66 204 109 202 152 C 200 194 168 220 120 220 C 72 220 40 194 38 152 C 36 109 74 66 120 24 Z',
      inner: 'M 120 41 C 160 78 189 114 188 150 C 186 186 159 207 120 207 C 81 207 54 186 52 150 C 51 114 80 78 120 41 Z'
    },
    oliveVault: {
      outer: 'M 38 106 A 82 78 0 0 1 202 106 L 212 110 L 212 124 L 200 128 L 200 202 L 210 208 L 210 220 L 30 220 L 30 208 L 40 202 L 40 128 L 28 124 L 28 110 Z',
      inner: 'M 51 106 A 69 65 0 0 1 189 106 L 189 203 Q 189 207 184 207 L 56 207 Q 51 207 51 203 Z'
    },
    tideHorizon: {
      outer: 'M 20 132 C 20 68 62 42 120 42 C 178 42 220 68 220 132 L 224 142 L 220 202 Q 218 216 204 216 L 36 216 Q 22 216 20 202 L 16 142 Z',
      inner: 'M 33 132 C 33 78 70 55 120 55 C 170 55 207 78 207 132 L 205 198 Q 204 203 198 203 L 42 203 Q 36 203 35 198 Z'
    },
    // Refined Round 2: crisp architectural pastoral trefoil conservatory window with sturdy flat base
    meadowClover: {
      outer: 'M 120 26 Q 158 26 168 62 Q 212 72 212 122 L 208 204 Q 206 218 192 218 L 48 218 Q 34 218 32 204 L 28 122 Q 28 72 72 62 Q 82 26 120 26 Z',
      inner: 'M 120 39 Q 150 39 158 72 Q 199 80 199 124 L 195 201 Q 194 206 188 206 L 52 206 Q 46 206 45 201 L 41 124 Q 41 80 82 72 Q 90 39 120 39 Z'
    },
    farmhouseShuttered: {
      outer: 'M 24 44 L 216 44 L 216 64 L 200 68 L 200 202 L 210 206 L 210 220 L 30 220 L 30 206 L 40 202 L 40 68 L 24 64 Z',
      inner: 'M 52 62 L 188 62 L 188 204 L 52 204 Z',
      pegs: [[38, 54], [202, 54]]
    },
    terracePergola: {
      outer: 'M 22 54 Q 120 22 218 54 L 216 72 L 194 74 L 194 206 Q 194 218 182 218 L 58 218 Q 46 218 46 206 L 46 74 L 24 72 Z',
      inner: 'M 58 204 L 58 106 A 62 56 0 0 1 182 106 L 182 204 Q 182 207 177 207 L 63 207 Q 58 207 58 204 Z'
    }
  };

  // =========================================================================
  // FRAME MATERIAL PALETTES (matching reference-art.js bevel grammar)
  // =========================================================================
  const FRAME_THEMES = {
    cedar: [
      { hi: '#B08564', mid: '#6E462C', lo: '#361F13', rim: '#150B06' },
      { hi: '#C9986E', mid: '#85522F', lo: '#402313', rim: '#150B06' },
      { hi: '#DEB07C', mid: '#9B6032', lo: '#4A2814', rim: '#150B06' },
      { hi: '#F0C88D', mid: '#B36E34', lo: '#542D14', rim: '#150B06' },
      { hi: '#FFE7AD', mid: '#CE8536', lo: '#5E3213', rim: '#150B06' }
    ],
    garden: [
      { hi: '#73AD8A', mid: '#34694B', lo: '#143322', rim: '#07170E' },
      { hi: '#8BC9A0', mid: '#398056', lo: '#163D27', rim: '#07170E' },
      { hi: '#ADE3BC', mid: '#409B64', lo: '#19492E', rim: '#07170E' },
      { hi: '#CFF5D8', mid: '#4BB372', lo: '#1D5635', rim: '#07170E' },
      { hi: '#F0FFE0', mid: '#63C985', lo: '#22613C', rim: '#07170E' }
    ],
    terracotta: [
      { hi: '#BA7C66', mid: '#783E2E', lo: '#3B1B14', rim: '#170907' },
      { hi: '#D68E6F', mid: '#944930', lo: '#471F14', rim: '#170907' },
      { hi: '#EDAA7E', mid: '#B35532', lo: '#522314', rim: '#170907' },
      { hi: '#FCC692', mid: '#CC6335', lo: '#5C2614', rim: '#170907' },
      { hi: '#FFE4B8', mid: '#DF7838', lo: '#662B14', rim: '#170907' }
    ],
    marketBrass: [
      { hi: '#A89770', mid: '#68593D', lo: '#30281A', rim: '#120E08' },
      { hi: '#C6AE7A', mid: '#806A42', lo: '#3B301C', rim: '#120E08' },
      { hi: '#E0C584', mid: '#9A7D46', lo: '#47381E', rim: '#120E08' },
      { hi: '#F4DA96', mid: '#B5904B', lo: '#524020', rim: '#120E08' },
      { hi: '#FFF0BE', mid: '#CFA452', lo: '#5E4720', rim: '#120E08' }
    ],
    olive: [
      { hi: '#A4AE86', mid: '#646E4A', lo: '#2F3620', rim: '#11150B' },
      { hi: '#BCC798', mid: '#788454', lo: '#374024', rim: '#11150B' },
      { hi: '#D6E0AE', mid: '#8C9B60', lo: '#414B29', rim: '#11150B' },
      { hi: '#EAF2C4', mid: '#A0B06D', lo: '#4B572E', rim: '#11150B' },
      { hi: '#F8FCD8', mid: '#B6C47B', lo: '#556333', rim: '#11150B' }
    ],
    coastal: [
      { hi: '#6CA2BD', mid: '#2D607D', lo: '#122E42', rim: '#08141F' },
      { hi: '#8CC4DE', mid: '#32789E', lo: '#153852', rim: '#08141F' },
      { hi: '#B4E0F0', mid: '#398EB5', lo: '#184361', rim: '#08141F' },
      { hi: '#D6F2FA', mid: '#4FA4C9', lo: '#1D4F70', rim: '#08141F' },
      { hi: '#ECFBFF', mid: '#6AC2DE', lo: '#215A7C', rim: '#08141F' }
    ],
    twilight: [
      { hi: '#8C84B5', mid: '#4B4578', lo: '#211E3D', rim: '#0D0B1C' },
      { hi: '#A69ED1', mid: '#5B5391', lo: '#28244A', rim: '#0D0B1C' },
      { hi: '#C2BBE8', mid: '#6D64AB', lo: '#302B59', rim: '#0D0B1C' },
      { hi: '#DDD8FA', mid: '#8075C2', lo: '#383169', rim: '#0D0B1C' },
      { hi: '#F4F0FF', mid: '#988CD9', lo: '#403878', rim: '#0D0B1C' }
    ],
    unearned: {
      hi: '#626A7D', mid: '#3D4454', lo: '#232833', rim: '#101218'
    }
  };

  // =========================================================================
  // CORE MEDAL COMPOSER (same bevel, line weight, strict vector primitives)
  // =========================================================================
  function composeMedal({ shapeKey, themeKey, stage, ariaLabel, earned, sceneFn, inlay = false, size = 112 }) {
    const sh = SHAPES[shapeKey];
    const clipId = uid('fclip');
    const frameGradId = uid('ffg');
    const innerRimId = uid('fir');

    const mat = earned
      ? (Array.isArray(FRAME_THEMES[themeKey]) ? FRAME_THEMES[themeKey][Math.min(4, Math.max(0, stage))] : FRAME_THEMES[themeKey])
      : FRAME_THEMES.unearned;

    const scene = sceneFn();

    let frameOrnaments = '';
    if (sh.pegs) {
      for (const [px, py] of sh.pegs) {
        frameOrnaments += `<circle cx="${px}" cy="${py}" r="3.4" fill="${mat.lo}" stroke="${mat.hi}" stroke-width="1.2"/>`;
      }
    }
    if (earned && shapeKey === 'marketCanopy') {
      frameOrnaments += `
        <line x1="88" y1="30" x2="80" y2="45" stroke="${mat.lo}" stroke-width="2" opacity="0.48"/>
        <line x1="120" y1="27" x2="120" y2="41" stroke="${mat.lo}" stroke-width="2" opacity="0.48"/>
        <line x1="152" y1="30" x2="160" y2="45" stroke="${mat.lo}" stroke-width="2" opacity="0.48"/>`;
    }
    if (earned && shapeKey === 'greenhouseGable') {
      frameOrnaments += `<rect x="108" y="30" width="24" height="7" rx="1.5" fill="${mat.hi}" opacity="${stage >= 4 ? '0.72' : '0.38'}"/>`;
    }
    if (earned && shapeKey === 'tideHorizon') {
      // Subtle recessed stone keystone ridge on coastal arch
      frameOrnaments += `<path d="M 104 44 L 136 44 L 132 53 L 108 53 Z" fill="${mat.hi}" opacity="0.52"/>`;
    }
    if (earned && inlay) {
      frameOrnaments += `<path d="${sh.inner}" fill="none" stroke="${mat.hi}" stroke-width="1.7" opacity="0.78"/>`;
    }

    return `<svg class="medal-svg" width="${size}" height="${size}" viewBox="0 0 240 240" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="${ariaLabel}">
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
    </svg>`;
  }

  // =========================================================================
  // UNEARNED STATE: PRE-DAWN WINDOW IN SLATE WITH ONE COLOURED SPARK
  // =========================================================================
  function buildUnearnedScene(id) {
    const skyId = uid('fun_sky');
    const accents = {
      firstFullWeek:        '#FFB84D',
      days30:               '#3CE068',
      days100:              '#FFD166',
      goodWeek:             '#FF9E40',
      goodMonth:            '#5EF28E',
      'habit-vegetables':   '#30D158',
      'habit-fruit':        '#FF6B4A',
      'habit-wholeGrains':  '#FFCA4B',
      'habit-nutsLegumes':  '#E89B42',
      'habit-fishOmega3':   '#42DDF0',
      'habit-freeSugar':    '#5CEBFF',
      'habit-satFat':       '#B8E65C',
      'habit-sodium':       '#88D6FF',
      'habit-redMeat':      '#4BE87A',
      'habit-processedMeat':'#FF8845',
      'habit-alcohol':      '#9CE8FF'
    };
    const spark = accents[id] || '#3CE068';

    let contour = '';
    let beacon = '';

    switch (id) {
      case 'firstFullWeek':
        contour = `
          <path d="M 44 146 Q 92 120 144 142 Q 174 128 196 144 L 196 214 L 44 214 Z" fill="#283142"/>
          <path d="M 44 176 L 196 176 L 196 214 L 44 214 Z" fill="#1C2230"/>
          <polygon points="74,176 96,176 92,158 78,158" fill="#323C50"/>`;
        beacon = `<circle cx="144" cy="108" r="5" fill="${spark}"/>`;
        break;

      case 'days30':
      case 'days100':
        contour = `
          <path d="M 42 148 Q 88 126 126 144 Q 162 126 198 146 L 198 214 L 42 214 Z" fill="#273042"/>
          <path d="M 88 144 L 88 118 A 32 24 0 0 1 152 118 L 152 144 Z" fill="#323C52"/>
          <path d="M 42 168 Q 120 152 198 170 L 198 214 L 42 214 Z" fill="#1B212E"/>`;
        beacon = `<rect x="116" y="122" width="8" height="10" rx="1.5" fill="${spark}"/>`;
        break;

      case 'goodWeek':
      case 'goodMonth':
        contour = `
          <path d="M 44 134 Q 84 108 130 130 Q 166 114 198 134 L 198 214 L 44 214 Z" fill="#273042"/>
          <rect x="66" y="108" width="22" height="28" fill="#323C52"/>
          <path d="M 44 174 L 198 174 L 198 214 L 44 214 Z" fill="#1B212E"/>
          <path d="M 64 174 A 24 14 0 0 1 112 174 Z M 122 174 A 24 14 0 0 1 174 174 Z" fill="#323C52"/>`;
        beacon = `<circle cx="144" cy="104" r="5" fill="${spark}"/>`;
        break;

      case 'habit-vegetables':
        contour = `
          <path d="M 46 138 Q 96 116 194 134 L 194 214 L 46 214 Z" fill="#2A3446"/>
          <path d="M 46 162 Q 124 140 194 164 L 194 214 L 46 214 Z" fill="#222B3B"/>
          <path d="M 46 184 Q 108 168 194 186 L 194 214 L 46 214 Z" fill="#19202C"/>`;
        beacon = `<path d="M 104 114 C 112 124 111 135 104 140 C 97 135 96 124 104 114 Z" fill="${spark}"/>`;
        break;

      case 'habit-fruit':
        contour = `
          <path d="M 42 152 Q 94 128 148 150 Q 178 136 198 152 L 198 214 L 42 214 Z" fill="#273042"/>
          <path d="M 96 40 L 200 40 L 200 112 Q 160 116 136 92 Q 112 72 96 40 Z" fill="#1D2433"/>
          <path d="M 42 178 Q 120 162 198 180 L 198 214 L 42 214 Z" fill="#1B212E"/>`;
        beacon = `<circle cx="144" cy="108" r="5.5" fill="${spark}"/>`;
        break;

      case 'habit-wholeGrains':
        contour = `
          <path d="M 46 138 Q 96 122 144 138 Q 174 128 196 140 L 196 214 L 46 214 Z" fill="#293142"/>
          <polygon points="128,132 150,132 146,100 132,100" fill="#343E54"/>
          <path d="M 46 164 Q 120 144 196 166 L 196 214 L 46 214 Z" fill="#1C2230"/>`;
        beacon = `<circle cx="139" cy="112" r="4.6" fill="${spark}"/>`;
        break;

      case 'habit-nutsLegumes':
        contour = `
          <path d="M 38 148 Q 88 126 142 150 Q 174 134 202 152 L 202 214 L 38 214 Z" fill="#283142"/>
          <path d="M 198 82 Q 148 86 104 108" fill="none" stroke="#364159" stroke-width="5" stroke-linecap="round"/>
          <path d="M 38 174 Q 120 156 202 178 L 202 214 L 38 214 Z" fill="#1B212E"/>`;
        beacon = `<circle cx="142" cy="118" r="5.2" fill="${spark}"/>`;
        break;

      case 'habit-fishOmega3':
        contour = `
          <rect x="38" y="132" width="164" height="82" fill="#1C2436"/>
          <path d="M 38 134 Q 80 124 120 134 Q 160 144 202 134 L 202 148 L 38 148 Z" fill="#283348"/>
          <path d="M 84 166 Q 114 152 146 166 Q 114 178 84 166 Z" fill="#32405A"/>`;
        beacon = `<circle cx="120" cy="166" r="4.8" fill="${spark}"/>`;
        break;

      case 'habit-freeSugar':
        contour = `
          <path d="M 44 134 Q 84 114 112 138 L 112 214 L 44 214 Z" fill="#263142"/>
          <path d="M 196 146 Q 158 128 132 156 L 132 214 L 196 214 Z" fill="#222C3D"/>
          <rect x="44" y="164" width="152" height="50" fill="#192130"/>
          <path d="M 96 122 Q 114 138 122 168" fill="none" stroke="#394961" stroke-width="5" stroke-linecap="round"/>`;
        beacon = `<circle cx="122" cy="170" r="5.2" fill="${spark}"/>`;
        break;

      case 'habit-satFat':
        contour = `
          <path d="M 44 152 Q 116 128 196 154 L 196 214 L 44 214 Z" fill="#283142"/>
          <circle cx="94" cy="120" r="24" fill="#303B4F"/>
          <rect x="91" y="138" width="6" height="24" fill="#1D2433"/>
          <path d="M 44 176 Q 124 158 196 178 L 196 214 L 44 214 Z" fill="#1B212E"/>`;
        beacon = `<circle cx="148" cy="112" r="5" fill="${spark}"/>`;
        break;

      case 'habit-sodium':
        contour = `
          <rect x="26" y="122" width="188" height="32" fill="#242E42"/>
          <rect x="26" y="152" width="188" height="60" fill="#1B2230"/>
          <rect x="46" y="162" width="64" height="14" rx="2" fill="#2C364A"/>
          <rect x="120" y="162" width="70" height="14" rx="2" fill="#2C364A"/>`;
        beacon = `<circle cx="150" cy="116" r="4.8" fill="${spark}"/>`;
        break;

      case 'habit-redMeat':
        contour = `
          <path d="M 38 148 Q 92 120 146 144 Q 178 128 202 146 L 202 214 L 38 214 Z" fill="#263240"/>
          <path d="M 38 172 Q 120 152 202 174 L 202 214 L 38 214 Z" fill="#1B2330"/>`;
        beacon = `<circle cx="108" cy="134" r="5" fill="${spark}"/>`;
        break;

      case 'habit-processedMeat':
        contour = `
          <path d="M 46 138 Q 96 116 146 136 Q 174 124 194 138 L 194 214 L 46 214 Z" fill="#283142"/>
          <rect x="46" y="176" width="148" height="36" fill="#1C2230"/>
          <path d="M 84 176 A 36 22 0 0 1 156 176 Z" fill="#323C52"/>`;
        beacon = `<circle cx="120" cy="158" r="5" fill="${spark}"/>`;
        break;

      case 'habit-alcohol':
      default:
        contour = `
          <path d="M 52 144 Q 94 124 136 142 Q 166 128 188 144 L 188 172 L 52 172 Z" fill="#262C42"/>
          <rect x="52" y="166" width="136" height="46" fill="#1B2030"/>
          <path d="M 108 118 L 128 118 L 126 132 C 136 140 136 164 130 166 L 106 166 C 100 164 100 140 110 132 Z" fill="#333E57"/>`;
        beacon = `<circle cx="118" cy="148" r="5" fill="${spark}"/>`;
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
        <circle cx="80" cy="72" r="1.5" fill="#5D6782" opacity="0.55"/>
        <circle cx="162" cy="66" r="1.5" fill="#5D6782" opacity="0.5"/>
        ${contour}
        ${beacon}`,
      breakout: ''
    };
  }

  // =========================================================================
  // 16 EARNED MINIATURE LANDSCAPES (ROUND 2 CRAFT UPGRADE)
  // =========================================================================

  // 1. firstFullWeek — ROUND 3 POLISH: Clean sunlit morning path on left-center, 7 crisp ridge pickets above sill, terracotta herb pot & mug with zero tangents!
  function sceneFirstFullWeek() {
    const skyId = uid('ffw_sky');
    // 7 crisp sunlit pale-wood fence pickets along the upper green ridge (cleanly clear of sill & cup!)
    const picketXs = [68, 85, 102, 119, 136, 153, 170];
    const fencePosts = picketXs.map((px, i) => {
      const py = 123 + Math.round(Math.sin(i * 0.55) * 3);
      return `<rect x="${px - 2.3}" y="${py}" width="4.6" height="17" rx="1.1" fill="#FFF3D6"/>`;
    }).join('');

    return {
      theme: 'cedar', stage: 2,
      defs: `<linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="144" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#184C7D"/>
        <stop offset="52%" stop-color="#53A8DC"/>
        <stop offset="100%" stop-color="#FFE6A3"/>
      </linearGradient>`,
      inside: `
        <rect x="44" y="34" width="152" height="178" fill="url(#${skyId})"/>
        <!-- Warm off-center morning sun climbing cleanly above the eastern garden ridge -->
        <circle cx="144" cy="84" r="23" fill="#FFD96B"/>
        <circle cx="144" cy="84" r="14.5" fill="#FFF7D6"/>
        <path d="M 58 80 Q 84 72 112 80 Q 88 85 58 84 Z" fill="#FFF8E2" opacity="0.52"/>
        <!-- Sunlit layered food-green garden hills -->
        <path d="M 44 128 Q 90 102 140 124 Q 170 110 196 124 L 196 184 L 44 184 Z" fill="#2BB35B"/>
        <!-- Crisp sunlit wooden garden fence (7 posts for every day of a full week!) -->
        <path d="M 60 131 Q 119 124 178 133" fill="none" stroke="#E8CCA0" stroke-width="2.4"/>
        ${fencePosts}
        <path d="M 44 142 Q 98 128 156 144 Q 178 138 196 144 L 196 196 L 44 196 Z" fill="#188242"/>
        <!-- Graceful sunlit garden trail curving gently down-center (clear of both pot and morning mug!) -->
        <path d="M 110 140 C 122 150 112 164 108 180 L 128 180 C 132 164 134 150 118 140 Z" fill="#FFE6AD"/>
        <!-- Deep foreground garden hedge providing rich dark backdrop behind pot & white cup -->
        <path d="M 44 164 Q 82 154 118 168 Q 158 152 196 164 L 196 196 L 44 196 Z" fill="#0D4725"/>
        <!-- Cozy warm cedar kitchen window sill -->
        <rect x="44" y="182" width="152" height="28" fill="#6E3A1C"/>
        <rect x="44" y="178" width="152" height="7" fill="#D99858"/>
        <!-- Sculpted terracotta herb pot resting asymmetrically on the left sill -->
        <path d="M 84 156 C 70 144 68 130 78 122 C 88 132 90 144 84 156 Z" fill="#30D158"/>
        <path d="M 88 156 C 100 142 110 134 116 134 C 110 148 100 156 88 156 Z" fill="#7BF29A"/>
        <path d="M 80 158 C 68 152 60 146 56 140 C 66 140 76 148 80 158 Z" fill="#22A852"/>
        <polygon points="67,156 101,156 95,184 73,184" fill="#C9562E"/>
        <polygon points="84,156 101,156 95,184 84,184" fill="#9E3B1C"/>
        <rect x="64" y="152" width="40" height="7" rx="2" fill="#E67142"/>
        <!-- Crisp morning ceramic cup resting on the sunny right sill against dark green hedge -->
        <rect x="142" y="167" width="18" height="17" rx="3" fill="#FFF6E2"/>
        <path d="M 160 170 C 167 170 167 180 160 180" fill="none" stroke="#FFF6E2" stroke-width="2.6"/>
        <rect x="144" y="167" width="14" height="3.5" fill="#D99A5B"/>`,
      breakout: ''
    };
  }

  // 2 & 3. days30 & days100 — The Garden Conservatory (Sister pair! days100 is clearly the richer sister)
  function sceneConservatory(rich) {
    const skyId = uid('con_sky');
    const skies = rich
      ? ['#14375C', '#D66B3B', '#FFE89E']
      : ['#1D5C96', '#5FB4E3', '#EAF7D8'];

    const hillBack  = rich ? '#1E7A42' : '#2E9656';
    const hillMid   = rich ? '#145C32' : '#227D46';
    const hillFront = rich ? '#0C3D21' : '#14522D';
    const rowLit    = rich ? '#46E072' : '#40CC6A';
    const rowWarm   = rich ? '#FFB847' : '#8CF0A4';

    const glassFill = rich ? '#FFE182' : '#CFEFFF';
    const glassHi   = rich ? '#FFF7D4' : '#F2FAFF';
    const domeRib   = rich ? '#4A2612' : '#25455C';

    let harvestDots = '';
    if (rich) {
      const pts = [[70,158,'#FF6140'],[86,164,'#FFB838'],[156,158,'#FF6140'],[170,166,'#FFD452'],[76,178,'#FFD452'],[162,180,'#FF6140'],[96,174,'#FF7847'],[144,174,'#FFB838']];
      for (const [x, y, c] of pts) {
        harvestDots += `<circle cx="${x}" cy="${y}" r="3.6" fill="${c}"/>`;
      }
    }

    let breakout = '';
    if (rich) {
      // Richer sister breakout: vines hugging exact roofline angle + gleaming gilded conservatory spire inside y>=5
      breakout = `
        <g>
          <path d="M 102 38 C 84 36 68 42 56 54 C 72 52 88 50 102 44 Z" fill="#30D158" stroke="#0C2916" stroke-width="1.6"/>
          <path d="M 138 38 C 156 36 172 42 184 54 C 168 52 152 50 138 44 Z" fill="#6BF08C" stroke="#0C2916" stroke-width="1.6"/>
          <path d="M 108 32 C 96 20 84 18 74 22 C 84 30 94 34 108 35 Z" fill="#7BF59C" stroke="#0C2916" stroke-width="1.5"/>
          <path d="M 132 32 C 144 20 156 18 166 22 C 156 30 146 34 132 35 Z" fill="#30D158" stroke="#0C2916" stroke-width="1.5"/>
          <path d="M 107 28 L 120 5 L 133 28 Z" fill="#FFD261" stroke="#2B1408" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 120 5 L 133 28 L 120 28 Z" fill="#C97622"/>
          <circle cx="120" cy="17" r="3.2" fill="#FFF7D4"/>
          <circle cx="84" cy="36" r="4" fill="#FF6640" stroke="#241008" stroke-width="1.3"/>
          <circle cx="156" cy="36" r="4" fill="#FFBD3D" stroke="#241008" stroke-width="1.3"/>
        </g>`;
    }

    return {
      theme: 'cedar',
      stage: rich ? 4 : 2,
      inlay: rich,
      defs: `<linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="146" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="56%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="42" y="36" width="156" height="176" fill="url(#${skyId})"/>
        <!-- Clear sky separation for morning sun on days30 (zero roof/dome clipping!) vs golden halo on days100 -->
        <circle cx="${rich ? 120 : 88}" cy="${rich ? 86 : 77}" r="${rich ? 30 : 12.5}" fill="${rich ? '#FFE182' : '#FFF4CC'}"/>
        ${rich ? `<circle cx="120" cy="86" r="19" fill="#FFF8DC"/>` : ''}
        <!-- Distant rolling hills -->
        <path d="M 42 138 Q 78 114 120 130 Q 162 112 198 136 L 198 164 L 42 164 Z" fill="${hillBack}"/>
        <!-- Iconic Garden Conservatory Pavilion sitting proudly on the crest -->
        <path d="M 76 144 L 76 116 A 44 30 0 0 1 164 116 L 164 144 Z" fill="${glassFill}" stroke="${domeRib}" stroke-width="2.4"/>
        <path d="M 94 144 L 94 114 A 26 24 0 0 1 146 114 L 146 144 Z" fill="${glassHi}" opacity="0.72"/>
        <line x1="120" y1="86" x2="120" y2="144" stroke="${domeRib}" stroke-width="2.2"/>
        <line x1="98" y1="92" x2="98" y2="144" stroke="${domeRib}" stroke-width="1.8"/>
        <line x1="142" y1="92" x2="142" y2="144" stroke="${domeRib}" stroke-width="1.8"/>
        <line x1="76" y1="118" x2="164" y2="118" stroke="${domeRib}" stroke-width="2"/>
        <polygon points="113,87 120,76 127,87" fill="${domeRib}"/>
        <!-- Terraced lush garden beds sweeping down both flanks -->
        <path d="M 42 142 Q 120 132 198 142 L 198 212 L 42 212 Z" fill="${hillMid}"/>
        <path d="M 42 158 Q 84 146 114 156 L 106 174 Q 78 164 42 174 Z" fill="${rowLit}"/>
        <path d="M 198 158 Q 156 146 126 156 L 134 174 Q 162 164 198 174 Z" fill="${rowLit}"/>
        <path d="M 42 176 Q 82 168 108 180 L 98 208 L 42 208 Z" fill="${hillFront}"/>
        <path d="M 198 176 Q 158 168 132 180 L 142 208 L 198 208 Z" fill="${hillFront}"/>
        <!-- Winding sunlit garden path leading straight into the conservatory door -->
        <path d="M 98 208 C 106 184 114 164 116 142 L 124 142 C 126 164 134 184 142 208 Z" fill="${rich ? '#FFE29A' : '#EED9AC'}"/>
        <rect x="114" y="128" width="12" height="16" rx="6" fill="${rich ? '#FF982E' : '#4B7B94'}"/>
        <!-- Sunlit terrace edge lines -->
        <path d="M 48 166 Q 78 158 106 166" fill="none" stroke="${rowWarm}" stroke-width="2.4" stroke-linecap="round"/>
        <path d="M 192 166 Q 162 158 134 166" fill="none" stroke="${rowWarm}" stroke-width="2.4" stroke-linecap="round"/>
        ${harvestDots}`,
      breakout
    };
  }

  // 4 & 5. goodWeek & goodMonth — ROUND 2 REDRAW: Picturesque Asymmetric Market Hill Town & Abundant Lower Produce Counter!
  function sceneMarketSquare(rich) {
    const skyId = uid('mkt_sky');
    const skies = rich
      ? ['#14325E', '#D95D32', '#FFE58A']
      : ['#145FA6', '#4CAFF0', '#FFF2C9'];

    const hillBack = rich ? '#24663E' : '#2FA65A';
    const villaWall = rich ? '#FFD699' : '#FFF3D6';
    const villaShade = rich ? '#DBA066' : '#E0C799';
    const roofFill = rich ? '#C9401E' : '#DE5B34';

    const lanterns = rich ? `
      <path d="M 48 74 Q 120 94 192 74" fill="none" stroke="#2B140A" stroke-width="1.8"/>
      <circle cx="72" cy="81" r="4.5" fill="#FFE07A"/>
      <circle cx="96" cy="85" r="4.8" fill="#FF8438"/>
      <circle cx="120" cy="87" r="5.2" fill="#FFF3B8"/>
      <circle cx="144" cy="85" r="4.8" fill="#FF8438"/>
      <circle cx="168" cy="81" r="4.5" fill="#FFE07A"/>` : '';

    // Richer, lower-sited market stall counter (no dead brown slab!) with sculptural abundant produce crates!
    const harvestTable = rich ? `
      <!-- Wooden market stall counter & woven slatted apron -->
      <rect x="48" y="182" width="144" height="28" fill="#592A14"/>
      <rect x="48" y="178" width="144" height="7" fill="#E3A35C"/>
      <line x1="78" y1="185" x2="78" y2="208" stroke="#3B1A0B" stroke-width="2"/>
      <line x1="120" y1="185" x2="120" y2="208" stroke="#3B1A0B" stroke-width="2"/>
      <line x1="162" y1="185" x2="162" y2="208" stroke="#3B1A0B" stroke-width="2"/>
      <!-- Overflowing harvest crates: lush greens, ruby tomatoes, golden citrus & purple figs! -->
      <!-- Left leafy greens & crimson tomatoes -->
      <path d="M 56 174 C 54 146 78 134 98 148 C 106 154 106 174 106 174 Z" fill="#30D158"/>
      <path d="M 62 158 C 70 140 88 138 96 154 Z" fill="#8BF5A4"/>
      <circle cx="76" cy="160" r="10" fill="#FF5032"/>
      <circle cx="92" cy="162" r="9.5" fill="#E3321C"/>
      <circle cx="84" cy="150" r="8" fill="#FF6E47"/>
      <!-- Center golden citrus & sunlit pears -->
      <circle cx="118" cy="158" r="12" fill="#FFB82E"/>
      <circle cx="134" cy="161" r="11" fill="#FF8524"/>
      <circle cx="126" cy="145" r="9.5" fill="#FFE27A"/>
      <!-- Right deep orchard herbs, ruby plums & figs -->
      <path d="M 140 174 C 142 146 168 136 184 150 L 184 174 Z" fill="#22A852"/>
      <circle cx="154" cy="160" r="9.5" fill="#9B47B8"/>
      <circle cx="169" cy="158" r="10" fill="#D13B5C"/>
      <circle cx="162" cy="147" r="8" fill="#FF6640"/>
      <!-- Crisp wooden market crate fronts -->
      <rect x="54" y="166" width="52" height="16" rx="2.5" fill="#BA7634" stroke="#4D2510" stroke-width="1.5"/>
      <line x1="58" y1="174" x2="102" y2="174" stroke="#7A4419" stroke-width="2"/>
      <rect x="104" y="165" width="38" height="17" rx="2.5" fill="#D18A3E" stroke="#4D2510" stroke-width="1.5"/>
      <line x1="108" y1="174" x2="138" y2="174" stroke="#7A4419" stroke-width="2"/>
      <rect x="140" y="166" width="46" height="16" rx="2.5" fill="#BA7634" stroke="#4D2510" stroke-width="1.5"/>
      <line x1="144" y1="174" x2="182" y2="174" stroke="#7A4419" stroke-width="2"/>`
    : `
      <rect x="48" y="184" width="144" height="26" fill="#522914"/>
      <rect x="48" y="180" width="144" height="6" fill="#CC8D4E"/>
      <!-- Clean sunlit morning market baskets (calmer sister of goodMonth) -->
      <path d="M 60 176 C 62 154 84 148 100 160 L 100 176 Z" fill="#30D158"/>
      <circle cx="80" cy="164" r="9" fill="#FF5838"/>
      <circle cx="118" cy="164" r="10.5" fill="#FFB833"/>
      <circle cx="132" cy="166" r="8.5" fill="#FF922B"/>
      <path d="M 144 176 C 146 154 168 150 180 162 L 180 176 Z" fill="#26B858"/>
      <rect x="58" y="168" width="44" height="14" rx="2.5" fill="#A86B32" stroke="#472310" stroke-width="1.4"/>
      <rect x="104" y="168" width="36" height="14" rx="2.5" fill="#BF7E3C" stroke="#472310" stroke-width="1.4"/>
      <rect x="142" y="168" width="40" height="14" rx="2.5" fill="#A86B32" stroke="#472310" stroke-width="1.4"/>`;

    let breakout = '';
    if (rich) {
      // Richer sister breakout: glowing golden harvest sun crest & botanical garland cleanly inside y>=6!
      breakout = `
        <g>
          <path d="M 94 32 A 26 24 0 0 1 146 32 Z" fill="#FFAA22" stroke="#182E1B" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 104 32 A 16 14 0 0 1 136 32 Z" fill="#FFF3BD"/>
          <path d="M 94 33 C 76 24 62 26 52 35 C 66 39 80 38 94 35 Z" fill="#30D158" stroke="#082414" stroke-width="1.5"/>
          <path d="M 146 33 C 164 24 178 26 188 35 C 174 39 160 38 146 35 Z" fill="#6BF291" stroke="#082414" stroke-width="1.5"/>
          <circle cx="78" cy="31" r="4.4" fill="#FF5E36" stroke="#1E120A" stroke-width="1.3"/>
          <circle cx="162" cy="31" r="4.4" fill="#FFD252" stroke="#1E120A" stroke-width="1.3"/>
        </g>`;
    }

    return {
      theme: 'garden',
      stage: rich ? 4 : 2,
      inlay: rich,
      defs: `<linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="148" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="${skies[0]}"/>
        <stop offset="56%" stop-color="${skies[1]}"/>
        <stop offset="100%" stop-color="${skies[2]}"/>
      </linearGradient>`,
      inside: `
        <rect x="38" y="34" width="164" height="178" fill="url(#${skyId})"/>
        <!-- Off-center poised sun on right sky balancing the clustered left hillside market town! -->
        <circle cx="${rich ? 142 : 144}" cy="${rich ? 90 : 84}" r="${rich ? 28 : 19}" fill="${rich ? '#FFE285' : '#FFF6D4'}"/>
        ${rich ? `<circle cx="142" cy="90" r="18" fill="#FFF9E0"/>` : ''}
        <!-- Asymmetric sweeping Mediterranean hillside -->
        <path d="M 38 142 Q 78 106 128 134 Q 166 118 202 138 L 202 178 L 38 178 Z" fill="${hillBack}"/>
        <!-- Picturesque asymmetric hillside market village cluster on left + slender belltower -->
        <rect x="58" y="114" width="22" height="32" fill="${villaWall}"/>
        <rect x="72" y="114" width="8" height="32" fill="${villaShade}"/>
        <polygon points="55,114 69,103 83,114" fill="${roofFill}"/>
        <!-- Tall sunlit stone campanile tower -->
        <rect x="82" y="96" width="16" height="50" fill="${villaWall}"/>
        <rect x="92" y="96" width="6" height="50" fill="${villaShade}"/>
        <polygon points="79,96 90,85 101,96" fill="${roofFill}"/>
        <rect x="87" y="102" width="6" height="9" rx="3" fill="${rich ? '#FFAA2E' : '#4D3B32'}"/>
        <!-- Lower sunlit terraced house beside it -->
        <rect x="100" y="124" width="20" height="22" fill="${villaWall}"/>
        <polygon points="97,124 110,115 123,124" fill="${roofFill}"/>
        ${rich ? `<rect x="64" y="122" width="6" height="8" rx="1" fill="#FFAA2E"/><rect x="106" y="130" width="5.5" height="7" rx="1" fill="#FFAA2E"/>` : ''}
        <!-- Slender cypress trees balancing the right hillside -->
        <path d="M 152 146 Q 156 108 160 146 Z M 166 146 Q 170 116 174 146 Z M 179 146 Q 182 122 185 146 Z" fill="#0F4726"/>
        <!-- Sunlit cobblestone piazza floor -->
        <path d="M 38 144 Q 120 138 202 144 L 202 182 L 38 182 Z" fill="${rich ? '#D98C4E' : '#E8BA80'}"/>
        ${lanterns}
        ${harvestTable}`,
      breakout
    };
  }

  // 6. habit-vegetables — ROUND 2 POLISH: Terraced Kitchen Garden + Sculpted Asymmetric Chard & Carrot Harvest!
  function sceneVegetables() {
    const skyId = uid('veg_sky');
    return {
      theme: 'garden', stage: 3,
      defs: `<linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="122" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#0D4F2E"/>
        <stop offset="56%" stop-color="#28AD5E"/>
        <stop offset="100%" stop-color="#E4FFD1"/>
      </linearGradient>`,
      inside: `
        <rect x="46" y="36" width="148" height="176" fill="url(#${skyId})"/>
        <circle cx="146" cy="82" r="19" fill="#FFF7CC"/>
        <!-- Sweeping graphic curved terraced vegetable rows -->
        <path d="M 46 116 Q 100 94 194 114 L 194 212 L 46 212 Z" fill="#1B8F48"/>
        <path d="M 46 130 Q 112 108 194 132 L 194 212 L 46 212 Z" fill="#30D158"/>
        <path d="M 46 144 Q 126 122 194 148 L 194 212 L 46 212 Z" fill="#136937"/>
        <path d="M 46 158 Q 106 138 194 164 L 194 212 L 46 212 Z" fill="#4AE372"/>
        <!-- Rich tilled chocolate-earth garden foreground bed -->
        <path d="M 46 174 Q 122 160 194 178 L 194 212 L 46 212 Z" fill="#382115"/>
        <path d="M 46 190 Q 120 178 194 192 L 194 212 L 46 212 Z" fill="#24140C"/>
        <!-- Sculpted leafy green Swiss chard / kale rosette anchored left-of-center -->
        <path d="M 102 196 C 76 180 64 156 70 132 C 88 142 98 160 102 182 Z" fill="#188743"/>
        <path d="M 104 196 C 128 182 140 160 136 138 C 120 146 110 162 104 182 Z" fill="#28B55B"/>
        <path d="M 102 194 C 86 164 88 134 104 110 C 120 134 120 164 102 194 Z" fill="#63F089"/>
        <line x1="103" y1="120" x2="103" y2="194" stroke="#E8FFE0" stroke-width="3.2" stroke-linecap="round"/>
        <line x1="103" y1="170" x2="80" y2="148" stroke="#B8FAD0" stroke-width="2.2" stroke-linecap="round"/>
        <line x1="103" y1="168" x2="124" y2="152" stroke="#B8FAD0" stroke-width="2.2" stroke-linecap="round"/>
        <!-- Freshly pulled bright orange heirloom carrot & feathery fronds resting diagonally on right soil -->
        <path d="M 156 156 C 158 140 166 130 174 128 C 170 140 164 150 156 156 Z" fill="#46E372"/>
        <path d="M 154 156 C 148 142 148 130 154 124 C 160 134 158 146 154 156 Z" fill="#8BF5A4"/>
        <path d="M 144 154 Q 158 152 164 162 L 136 198 Q 130 202 128 196 Z" fill="#FF7B1C"/>
        <path d="M 144 154 Q 152 153 156 158 L 132 196 L 128 196 Z" fill="#FFA640"/>
        <line x1="142" y1="168" x2="150" y2="173" stroke="#C94E0A" stroke-width="2" stroke-linecap="round"/>
        <line x1="136" y1="179" x2="143" y2="183" stroke="#C94E0A" stroke-width="2" stroke-linecap="round"/>`,
      breakout: `
        <g>
          <path d="M 120 26 C 98 20 86 12 82 5 C 102 6 114 14 120 26 Z" fill="#30D158" stroke="#072212" stroke-width="1.7"/>
          <path d="M 120 26 C 142 20 154 12 158 5 C 138 6 126 14 120 26 Z" fill="#8BF5A4" stroke="#072212" stroke-width="1.7"/>
          <path d="M 120 25 C 115 14 117 6 120 2 C 123 6 125 14 120 25 Z" fill="#DCFFE0" stroke="#072212" stroke-width="1.4"/>
        </g>`
    };
  }

  // 7. habit-fruit — ROUND 2 COMPLETE REDRAW: Asymmetric Sunlit Orchard Canopy & Sculpted Hanging Fruits (ZERO clown-face look!)
  function sceneFruit() {
    const skyId = uid('fr_sky');
    return {
      theme: 'terracotta', stage: 3,
      defs: `<linearGradient id="${skyId}" x1="120" y1="38" x2="120" y2="168" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#D95D2E"/>
        <stop offset="52%" stop-color="#FFA940"/>
        <stop offset="100%" stop-color="#FFF2BD"/>
      </linearGradient>`,
      inside: `
        <rect x="38" y="38" width="164" height="172" fill="url(#${skyId})"/>
        <!-- Soft off-center afternoon sun cleanly clear of the hanging pear -->
        <circle cx="76" cy="84" r="18.5" fill="#FFF6CF"/>
        <!-- Sweeping sunlit terraced orchard valley hills -->
        <path d="M 38 148 Q 78 122 128 144 Q 166 126 202 144 L 202 212 L 38 212 Z" fill="#289E52"/>
        <path d="M 38 168 Q 96 146 156 170 Q 182 160 202 168 L 202 212 L 38 212 Z" fill="#136937"/>
        <path d="M 38 186 Q 112 174 202 190 L 202 212 L 38 212 Z" fill="#0B3B1E"/>
        <!-- Warm sunlit dry-stone orchard lane curving diagonally from left -->
        <path d="M 78 208 C 96 188 122 172 134 146" fill="none" stroke="#FFE294" stroke-width="5" stroke-linecap="round"/>
        <!-- Dramatic ASYMMETRIC emerald orchard canopy arching from upper-right across the frame! -->
        <path d="M 90 38 L 202 38 L 202 122 C 176 124 152 108 134 94 C 114 80 100 62 90 38 Z" fill="#0E4A26"/>
        <path d="M 116 38 L 202 38 L 202 98 C 178 96 156 86 142 74 C 128 62 120 50 116 38 Z" fill="#1E7D42"/>
        <!-- Sturdy dark-wood orchard bough sweeping down-left from right rim -->
        <path d="M 200 68 Q 144 68 92 106" fill="none" stroke="#4D2412" stroke-width="6" stroke-linecap="round"/>
        <!-- Hero Fruit 1: Lush crimson-ruby orchard apple hanging low-right against bright golden valley -->
        <line x1="152" y1="74" x2="152" y2="94" stroke="#4D2412" stroke-width="3"/>
        <path d="M 152 94 C 134 90 124 106 128 124 C 132 138 144 144 152 140 C 160 144 172 138 176 124 C 180 106 170 90 152 94 Z" fill="#E83622"/>
        <path d="M 152 94 C 170 90 180 106 176 124 C 172 138 160 144 152 140 Z" fill="#B52014"/>
        <ellipse cx="141" cy="110" rx="5.2" ry="8" fill="#FF946E" transform="rotate(-22 141 110)"/>
        <!-- Hero Fruit 2: Golden sunlit pear hanging gracefully mid-left -->
        <line x1="104" y1="98" x2="104" y2="112" stroke="#4D2412" stroke-width="2.8"/>
        <path d="M 104 110 C 96 110 92 120 88 130 C 83 144 90 158 104 158 C 118 158 125 144 120 130 C 116 120 112 110 104 110 Z" fill="#FFBD2E"/>
        <path d="M 104 110 C 112 110 116 120 120 130 C 125 144 118 158 104 158 Z" fill="#E08B1A"/>
        <ellipse cx="97" cy="138" rx="4.2" ry="7" fill="#FFF0A8" transform="rotate(-14 97 138)"/>
        <!-- Crisp vibrant leaves framing both stems -->
        <path d="M 152 92 C 140 80 128 80 122 86 C 132 94 142 96 152 92 Z" fill="#46E372"/>
        <path d="M 104 110 C 114 98 126 98 132 104 C 122 112 112 114 104 110 Z" fill="#7BF59C"/>
        <!-- Small bright coral tangerine peeking high-right in the canopy -->
        <circle cx="176" cy="84" r="11" fill="#FF7B24"/>
        <circle cx="172" cy="80" r="3.4" fill="#FFD88A"/>`,
      breakout: `
        <g>
          <path d="M 120 26 C 102 18 90 12 86 6 C 104 6 114 14 120 26 Z" fill="#30D158" stroke="#082414" stroke-width="1.6"/>
          <path d="M 120 26 C 138 18 150 12 154 6 C 136 6 126 14 120 26 Z" fill="#7BF29A" stroke="#082414" stroke-width="1.6"/>
          <circle cx="120" cy="24" r="7.5" fill="#FF5436" stroke="#240C08" stroke-width="1.7"/>
          <circle cx="117.5" cy="21.5" r="2.2" fill="#FFE0B5"/>
        </g>`
    };
  }

  // 8. habit-wholeGrains — ROUND 2 POLISH: Golden Wheat Valley (Swaying breezy golden stalks & tightly anchored grain crest!)
  function sceneWholeGrains() {
    const skyId = uid('wg_sky');
    return {
      theme: 'marketBrass', stage: 3,
      defs: `<linearGradient id="${skyId}" x1="120" y1="38" x2="120" y2="126" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#144D96"/>
        <stop offset="56%" stop-color="#3C9BE0"/>
        <stop offset="100%" stop-color="#FFF0BF"/>
      </linearGradient>`,
      inside: `
        <rect x="46" y="38" width="148" height="174" fill="url(#${skyId})"/>
        <circle cx="88" cy="82" r="18" fill="#FFF4C2"/>
        <!-- Distant hillside ridge & stone windmill -->
        <path d="M 46 122 Q 94 102 146 118 Q 174 110 194 120 L 194 166 L 46 166 Z" fill="#B57224"/>
        <polygon points="130,114 150,114 146,84 134,84" fill="#FFF2D4"/>
        <path d="M 132 85 Q 140 74 148 85 Z" fill="#7D3E1B"/>
        <line x1="122" y1="70" x2="158" y2="104" stroke="#3D2112" stroke-width="2.6" stroke-linecap="round"/>
        <line x1="158" y1="70" x2="122" y2="104" stroke="#3D2112" stroke-width="2.6" stroke-linecap="round"/>
        <circle cx="140" cy="87" r="2.6" fill="#FFE08A"/>
        <!-- Sweeping layered golden wheat waves -->
        <path d="M 46 136 Q 94 118 148 136 Q 176 128 194 134 L 194 212 L 46 212 Z" fill="#D99026"/>
        <path d="M 46 154 Q 108 136 194 158 L 194 212 L 46 212 Z" fill="#F2B438"/>
        <path d="M 46 178 Q 120 160 194 180 L 194 212 L 46 212 Z" fill="#9E5B1C"/>
        <!-- Gracefully swaying golden grain stalks & sweeping grass blades -->
        <path d="M 70 208 Q 80 172 98 138" fill="none" stroke="#6E3B12" stroke-width="3.6" stroke-linecap="round"/>
        <path d="M 70 208 Q 82 174 98 138" fill="none" stroke="#FFD670" stroke-width="1.3" stroke-linecap="round"/>
        <path d="M 110 208 Q 116 170 126 132" fill="none" stroke="#6E3B12" stroke-width="4" stroke-linecap="round"/>
        <path d="M 110 208 Q 118 172 126 132" fill="none" stroke="#FFE085" stroke-width="1.4" stroke-linecap="round"/>
        <path d="M 146 208 Q 152 174 162 142" fill="none" stroke="#6E3B12" stroke-width="3.6" stroke-linecap="round"/>
        <path d="M 146 208 Q 154 176 162 142" fill="none" stroke="#FFD670" stroke-width="1.3" stroke-linecap="round"/>
        <!-- Flowing golden wheat leaf blades at bottom -->
        <path d="M 60 208 Q 84 184 112 192 Q 86 198 68 208 Z" fill="#E8A42E"/>
        <path d="M 178 208 Q 156 184 128 194 Q 154 200 170 208 Z" fill="#E8A42E"/>
        <!-- Stylized geometric golden grain heads -->
        <ellipse cx="94" cy="144" rx="5" ry="9" fill="#FFE694" transform="rotate(-14 94 144)"/>
        <ellipse cx="103" cy="148" rx="5" ry="9" fill="#FFCA4A" transform="rotate(26 103 148)"/>
        <ellipse cx="99" cy="134" rx="4.5" ry="8" fill="#FFF3C2" transform="rotate(10 99 134)"/>

        <ellipse cx="121" cy="140" rx="5.5" ry="10" fill="#FFE694" transform="rotate(-14 121 140)"/>
        <ellipse cx="131" cy="143" rx="5.5" ry="10" fill="#FFCA4A" transform="rotate(24 131 143)"/>
        <ellipse cx="127" cy="128" rx="5" ry="9.5" fill="#FFF7D4" transform="rotate(8 127 128)"/>

        <ellipse cx="158" cy="148" rx="5" ry="9" fill="#FFE694" transform="rotate(-12 158 148)"/>
        <ellipse cx="166" cy="152" rx="5" ry="9" fill="#FFCA4A" transform="rotate(26 166 152)"/>
        <ellipse cx="163" cy="138" rx="4.5" ry="8" fill="#FFF3C2" transform="rotate(10 163 138)"/>`,
      breakout: `
        <g>
          <!-- Anchored golden wheat crown nestled snugly onto the granary turret -->
          <ellipse cx="106" cy="21" rx="5.2" ry="9.5" fill="#FFD666" stroke="#2B1608" stroke-width="1.5" transform="rotate(-38 106 21)"/>
          <ellipse cx="134" cy="21" rx="5.2" ry="9.5" fill="#FFE694" stroke="#2B1608" stroke-width="1.5" transform="rotate(38 134 21)"/>
          <ellipse cx="120" cy="17" rx="5" ry="10" fill="#FFF5C4" stroke="#2B1608" stroke-width="1.5"/>
        </g>`
    };
  }

  // 9. habit-nutsLegumes — ROUND 2 POLISH: Autumn Chestnut & Pod Grove (Clean sun placement, twin hazelnuts + vibrant pod!)
  function sceneNutsLegumes() {
    const skyId = uid('nl_sky');
    return {
      theme: 'cedar', stage: 3,
      defs: `<linearGradient id="${skyId}" x1="120" y1="38" x2="120" y2="150" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#304A38"/>
        <stop offset="48%" stop-color="#C98A3A"/>
        <stop offset="100%" stop-color="#FFF0BC"/>
      </linearGradient>`,
      inside: `
        <rect x="38" y="38" width="164" height="172" fill="url(#${skyId})"/>
        <!-- Sun positioned cleanly between the pod and nut with zero tangent clash! -->
        <circle cx="114" cy="108" r="24" fill="#FFF5CC"/>
        <!-- Rolling warm autumn woodland hills -->
        <path d="M 38 148 Q 88 122 140 146 Q 174 130 202 148 L 202 210 L 38 210 Z" fill="#5D7838"/>
        <path d="M 38 168 Q 108 146 202 170 L 202 210 L 38 210 Z" fill="#4D2D18"/>
        <path d="M 38 186 Q 118 172 202 188 L 202 210 L 38 210 Z" fill="#2B170C"/>
        <path d="M 92 208 Q 124 184 114 162" fill="none" stroke="#E8B872" stroke-width="4.5" stroke-linecap="round"/>
        <!-- Graceful overarching woodland branch silhouetted against the bright golden sky -->
        <path d="M 200 72 Q 144 64 80 94" fill="none" stroke="#3B1E10" stroke-width="6.5" stroke-linecap="round"/>
        <!-- Sculpted emerald bean/legume pod arching cleanly along the left side -->
        <path d="M 68 98 C 66 126 84 148 108 148 C 94 136 86 118 86 96 C 78 92 70 94 68 98 Z" fill="#30D158" stroke="#143D20" stroke-width="1.8"/>
        <circle cx="80" cy="110" r="4.6" fill="#9AF7AE"/>
        <circle cx="86" cy="124" r="5" fill="#9AF7AE"/>
        <circle cx="96" cy="136" r="4.4" fill="#9AF7AE"/>
        <!-- Twin warm-chestnut hazelnuts/acorns hanging on the right branch -->
        <!-- Smaller back companion nut -->
        <path d="M 152 104 C 152 120 160 130 168 132 C 176 130 184 120 184 104 Z" fill="#8C4218"/>
        <path d="M 149 105 C 149 94 187 94 187 105 Q 168 110 149 105 Z" fill="#3D1E0E"/>
        <!-- Larger foreground hero chestnut -->
        <path d="M 122 106 C 122 128 134 142 144 145 C 154 142 166 128 166 106 Z" fill="#B55C24"/>
        <path d="M 144 106 L 166 106 C 166 128 154 142 144 145 Z" fill="#7D3712"/>
        <ellipse cx="136" cy="120" rx="4.6" ry="7.6" fill="#EDA35E" transform="rotate(-12 136 120)"/>
        <path d="M 118 108 C 118 92 170 92 170 108 Q 144 114 118 108 Z" fill="#4D2612"/>
        <path d="M 124 104 Q 144 98 164 104" fill="none" stroke="#C4854C" stroke-width="2.2" stroke-linecap="round"/>
        <line x1="144" y1="78" x2="144" y2="96" stroke="#3B1E10" stroke-width="3.6" stroke-linecap="round"/>
        <!-- Crisp woodland leaves -->
        <path d="M 152 78 C 166 62 182 60 192 68 C 180 80 166 84 152 78 Z" fill="#78A842"/>
        <path d="M 112 80 C 104 64 110 52 122 48 C 128 62 124 74 112 80 Z" fill="#42B85E"/>`,
      breakout: `
        <g>
          <path d="M 120 28 C 104 18 94 14 88 14 C 94 24 106 30 120 30 Z" fill="#8AB84B" stroke="#1E2B10" stroke-width="1.5"/>
          <path d="M 120 28 C 136 18 146 14 152 14 C 146 24 134 30 120 30 Z" fill="#42B85E" stroke="#122B18" stroke-width="1.5"/>
          <ellipse cx="120" cy="22" rx="6.5" ry="7.5" fill="#C46B2B" stroke="#261208" stroke-width="1.6"/>
          <path d="M 113 19 Q 120 13 127 19 Z" fill="#4A2410"/>
        </g>`
    };
  }

  // 10. habit-fishOmega3 — ROUND 2 POLISH: Morning Fishing Cove (Crisp sun-sail separation + streamlined coastal fish!)
  function sceneFishOmega3() {
    const skyId = uid('fo_sky');
    const seaId = uid('fo_sea');
    return {
      theme: 'coastal', stage: 3,
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="38" x2="120" y2="114" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#144482"/>
          <stop offset="56%" stop-color="#4AA4DB"/>
          <stop offset="100%" stop-color="#FFD8A8"/>
        </linearGradient>
        <linearGradient id="${seaId}" x1="120" y1="108" x2="120" y2="208" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#189AB8"/>
          <stop offset="48%" stop-color="#0B609C"/>
          <stop offset="100%" stop-color="#07274D"/>
        </linearGradient>`,
      inside: `
        <rect x="36" y="38" width="168" height="80" fill="url(#${skyId})"/>
        <!-- Clean separation between morning sun on left & fishing boat mid-right -->
        <circle cx="80" cy="76" r="17" fill="#FFE8A6"/>
        <path d="M 136 112 Q 168 86 202 98 L 202 118 L 136 118 Z" fill="#265E70"/>
        <polygon points="122,74 136,104 122,104" fill="#FFF8E8"/>
        <polygon points="120,82 110,104 120,104" fill="#D4F2FF"/>
        <path d="M 108 105 L 138 105 L 134 111 L 112 111 Z" fill="#6E391E"/>
        <!-- Crystal-clear coastal cove water -->
        <rect x="36" y="110" width="168" height="102" fill="url(#${seaId})"/>
        <path d="M 36 112 Q 78 104 120 112 Q 162 120 204 112" fill="none" stroke="#BDF6FF" stroke-width="3.2"/>
        <polygon points="74,112 96,112 126,204 94,204" fill="#8BF0FF" opacity="0.16"/>
        <polygon points="108,112 124,112 154,204 132,204" fill="#8BF0FF" opacity="0.12"/>
        <!-- Hero sleek silver-blue mackerel/salmon swimming right -->
        <path d="M 68 152 C 88 130 128 128 158 148 C 128 166 88 168 68 152 Z" fill="#E8FAFF"/>
        <path d="M 68 152 C 88 130 128 128 158 148 C 126 144 92 146 68 152 Z" fill="#5CCEF2"/>
        <polygon points="72,152 53,137 59,152 53,167" fill="#32A8D9"/>
        <path d="M 104 134 Q 114 122 125 134 Z" fill="#FF8C52"/>
        <circle cx="140" cy="146" r="2.8" fill="#082442"/>
        <!-- Companion coral-silver fish swimming left -->
        <path d="M 170 180 C 152 164 122 164 98 178 C 122 192 152 194 170 180 Z" fill="#FFE8C2"/>
        <path d="M 170 180 C 152 164 122 164 98 178 C 122 175 148 176 170 180 Z" fill="#FF9259"/>
        <polygon points="165,180 182,169 177,180 182,191" fill="#E66E38"/>
        <circle cx="112" cy="177" r="2.4" fill="#082442"/>
        <circle cx="164" cy="134" r="3" fill="#D4FAFF" opacity="0.8"/>
        <circle cx="172" cy="126" r="2" fill="#D4FAFF" opacity="0.65"/>`,
      breakout: `
        <g>
          <path d="M 92 34 C 102 16 126 12 144 22 C 134 22 126 26 126 32 C 114 30 102 31 92 34 Z" fill="#46D6EB" stroke="#082238" stroke-width="1.6" stroke-linejoin="round"/>
          <path d="M 100 30 C 108 18 126 16 140 22 C 128 20 114 24 100 30 Z" fill="#E8FAFF"/>
        </g>`
    };
  }

  // 11. habit-freeSugar — ROUND 2 COMPLETE REDRAW: Asymmetric Highland Spring Cascade (ZERO lightbulb/mushroom illusion!)
  function sceneFreeSugar() {
    const skyId = uid('fs_sky');
    const poolId = uid('fs_pl');
    return {
      theme: 'coastal', stage: 4,
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="38" x2="120" y2="146" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#0E567A"/>
          <stop offset="56%" stop-color="#4ACAE8"/>
          <stop offset="100%" stop-color="#E8FDFF"/>
        </linearGradient>
        <linearGradient id="${poolId}" x1="120" y1="146" x2="120" y2="208" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#6BF0FF"/>
          <stop offset="52%" stop-color="#179DC7"/>
          <stop offset="100%" stop-color="#094466"/>
        </linearGradient>`,
      inside: `
        <rect x="38" y="38" width="164" height="174" fill="url(#${skyId})"/>
        <!-- Soft off-center alpine morning sun clearing on upper-right (breaks symmetry!) -->
        <circle cx="144" cy="86" r="15" fill="#FFFFFF" opacity="0.92"/>
        <path d="M 74 88 Q 100 80 124 88 Q 102 93 74 92 Z" fill="#FFFFFF" opacity="0.5"/>
        <!-- Asymmetric stepped mossy highland spring ledges (high left rock lip -> cascading diagonal stream!) -->
        <path d="M 38 112 Q 78 96 112 114 L 116 144 L 38 144 Z" fill="#1F8A59"/>
        <path d="M 38 124 Q 76 114 106 130 L 106 168 L 38 168 Z" fill="#174452"/>
        <path d="M 202 126 Q 168 114 140 138 L 140 176 L 202 176 Z" fill="#166E49"/>
        <path d="M 202 142 Q 168 134 148 162 L 202 188 Z" fill="#113642"/>
        <!-- Pure luminous mountain spring pool -->
        <rect x="38" y="156" width="164" height="56" fill="url(#${poolId})"/>
        <!-- Diagonal curving ribbon of crystal-clear spring water pouring off the left moss ledge into the pool! -->
        <path d="M 90 116 C 110 118 126 134 134 166 L 106 166 C 102 140 94 128 80 122 Z" fill="#C4FAFF"/>
        <path d="M 94 120 C 108 124 118 138 122 165" fill="none" stroke="#FFFFFF" stroke-width="4" stroke-linecap="round"/>
        <path d="M 102 122 C 114 128 124 142 128 164" fill="none" stroke="#E0FDFF" stroke-width="2.2" stroke-linecap="round"/>
        <!-- Sparkling concentric ripples radiating across the clear pool -->
        <ellipse cx="122" cy="170" rx="26" ry="6" fill="none" stroke="#FFFFFF" stroke-width="2.8"/>
        <ellipse cx="122" cy="174" rx="44" ry="10" fill="none" stroke="#C2F8FF" stroke-width="2" opacity="0.76"/>
        <!-- Crisp sunlit wild mint sprig sprouting from the foreground left river stone -->
        <path d="M 78 164 C 66 150 66 136 78 128 C 86 138 86 152 78 164 Z" fill="#3EE06B"/>
        <path d="M 80 164 C 94 156 102 144 104 134 C 90 140 82 150 80 164 Z" fill="#8CF7AA"/>
        <line x1="78" y1="136" x2="78" y2="164" stroke="#E8FFEF" stroke-width="1.6"/>
        <!-- Smooth dark foreground river pebbles -->
        <ellipse cx="64" cy="174" rx="14" ry="7" fill="#133845"/>
        <ellipse cx="176" cy="176" rx="15" ry="7" fill="#133845"/>`,
      breakout: `
        <g>
          <!-- Pure crystalline water drop integrated cleanly onto the teardrop crown -->
          <path d="M 120 5 C 127 14 130 19 130 24 A 10 10 0 1 1 110 24 C 110 19 113 14 120 5 Z" fill="#7BF0FF" stroke="#08283B" stroke-width="1.8" stroke-linejoin="round"/>
          <ellipse cx="116.5" cy="22.5" rx="2.6" ry="4.2" fill="#FFFFFF" transform="rotate(-14 116.5 22.5)"/>
        </g>`
    };
  }

  // 12. habit-satFat — ROUND 2 POLISH: Sunlit Olive Grove (Rich sculpted olive foliage & crisp olive crown!)
  function sceneSatFat() {
    const skyId = uid('sf_sky');
    return {
      theme: 'olive', stage: 3,
      defs: `<linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="132" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#1A62AD"/>
        <stop offset="56%" stop-color="#6AC0ED"/>
        <stop offset="100%" stop-color="#FFF5D6"/>
      </linearGradient>`,
      inside: `
        <rect x="44" y="36" width="152" height="176" fill="url(#${skyId})"/>
        <circle cx="152" cy="76" r="19" fill="#FFF3BD"/>
        <!-- Sunlit Mediterranean terraced ochre & terracotta hills -->
        <path d="M 44 134 Q 90 108 138 128 Q 168 114 196 130 L 196 178 L 44 178 Z" fill="#D9A85B"/>
        <path d="M 44 150 Q 108 130 196 152 L 196 212 L 44 212 Z" fill="#B87639"/>
        <path d="M 44 172 Q 116 154 196 174 L 196 212 L 44 212 Z" fill="#6E4422"/>
        <path d="M 104 208 C 118 184 134 166 132 144" fill="none" stroke="#FFF1CE" stroke-width="6.5" stroke-linecap="round"/>
        <!-- Distant olive tree on right terrace -->
        <path d="M 156 152 L 156 128" stroke="#4D331E" stroke-width="4.5" stroke-linecap="round"/>
        <path d="M 136 128 C 134 110 152 102 168 108 C 180 112 180 130 164 134 C 150 136 138 134 136 128 Z" fill="#7D9C54"/>
        <path d="M 140 122 C 144 110 158 106 170 112 C 162 120 150 124 140 122 Z" fill="#C4DBA0"/>
        <!-- Hero sculptural silvery-sage olive tree on the left hillside -->
        <path d="M 88 180 C 86 158 92 146 96 134 M 90 152 Q 78 142 74 134 M 92 148 Q 106 138 112 130" fill="none" stroke="#3D2616" stroke-width="6.5" stroke-linecap="round"/>
        <!-- Sculpted organic windswept Mediterranean olive canopy (asymmetrical billowing tiers, zero face!) -->
        <path d="M 50 124 C 46 102 62 84 86 80 C 106 76 124 88 128 106 C 138 112 136 130 120 134 C 102 140 60 142 50 124 Z" fill="#547533"/>
        <path d="M 54 116 C 54 94 74 80 98 82 C 114 84 124 96 122 108 C 104 116 74 124 54 116 Z" fill="#8EAD5C"/>
        <path d="M 60 102 C 70 84 94 80 112 88 C 100 98 78 104 60 102 Z" fill="#DCEFB2"/>
        <path d="M 96 116 C 104 106 120 104 128 112 C 122 124 106 126 96 116 Z" fill="#A6C46C"/>
        <!-- Subtle sunlit silvery-olive fruit accents tucked naturally along bough edges -->
        <ellipse cx="68" cy="126" rx="3" ry="4.4" fill="#DCEB88" transform="rotate(-14 68 126)"/>
        <ellipse cx="116" cy="122" rx="3" ry="4.4" fill="#2E3D18" transform="rotate(12 116 122)"/>
        <ellipse cx="122" cy="116" rx="2.8" ry="4" fill="#DCEB88" transform="rotate(18 122 116)"/>`,
      breakout: `
        <g>
          <path d="M 120 28 C 100 18 88 14 80 14 C 88 24 102 31 120 31 Z" fill="#9EBF60" stroke="#202B10" stroke-width="1.6"/>
          <path d="M 120 28 C 140 18 152 14 160 14 C 152 24 138 31 120 31 Z" fill="#DCF0B0" stroke="#202B10" stroke-width="1.6"/>
          <ellipse cx="120" cy="24" rx="5.2" ry="7" fill="#78993E" stroke="#202B10" stroke-width="1.6"/>
          <ellipse cx="118.5" cy="22" rx="1.6" ry="2.6" fill="#E6F5B8"/>
        </g>`
    };
  }

  // 13. habit-sodium — ROUND 2 POLISH: Calm Sea Beside the Salt Pans (Anchored dark foreground stone edge, gull moved cleanly into sky!)
  function sceneSodium() {
    const skyId = uid('so_sky');
    const seaId = uid('so_sea');
    return {
      theme: 'coastal', stage: 2,
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="48" x2="120" y2="124" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#2268A8"/>
          <stop offset="56%" stop-color="#7CC4E8"/>
          <stop offset="100%" stop-color="#FFF5DB"/>
        </linearGradient>
        <linearGradient id="${seaId}" x1="120" y1="112" x2="120" y2="148" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#0D5C99"/>
          <stop offset="100%" stop-color="#299CC4"/>
        </linearGradient>`,
      inside: `
        <rect x="26" y="48" width="188" height="160" fill="url(#${skyId})"/>
        <circle cx="152" cy="92" r="18" fill="#FFF4CC"/>
        <path d="M 48 84 Q 76 76 104 84 Q 80 89 48 88 Z" fill="#FFFFFF" opacity="0.62"/>
        <!-- Delicate coastal sea-gull gliding inside the peaceful sky -->
        <path d="M 96 96 Q 103 90 110 95 Q 117 90 124 96" fill="none" stroke="#184266" stroke-width="2.2" stroke-linecap="round"/>
        <!-- Calm open sea horizon -->
        <rect x="26" y="110" width="188" height="36" fill="url(#${seaId})"/>
        <line x1="124" y1="118" x2="180" y2="118" stroke="#FFF4D1" stroke-width="2.4" stroke-linecap="round" opacity="0.82"/>
        <line x1="134" y1="126" x2="170" y2="126" stroke="#D8F4FF" stroke-width="2" stroke-linecap="round" opacity="0.65"/>
        <!-- Crisp sunlit coastal levee wall & geometric salt-pan basins -->
        <rect x="26" y="138" width="188" height="70" fill="#526473"/>
        <!-- Back mineral pan row -->
        <polygon points="34,144 112,144 106,162 28,162" fill="#B8EDFA"/>
        <polygon points="120,144 206,144 210,162 116,162" fill="#F5DFD6"/>
        <!-- Front mirror salt pans -->
        <polygon points="28,168 104,168 96,194 28,194" fill="#FFF8EE"/>
        <polygon points="114,168 210,168 210,194 108,194" fill="#8CDDF0"/>
        <!-- Crisp stone salt-pan walkway & white mineral salt pyramid -->
        <polygon points="112,142 120,142 108,198 96,198" fill="#E3D7C8"/>
        <polygon points="62,142 74,129 86,142" fill="#FFFFFF"/>
        <polygon points="74,129 86,142 74,142" fill="#D0E0EB"/>
        <!-- Grounded dark coastal quay foreground anchor -->
        <rect x="26" y="193" width="188" height="16" fill="#2A3C4D"/>
        <line x1="128" y1="181" x2="188" y2="181" stroke="#FFFFFF" stroke-width="2.4" stroke-linecap="round" opacity="0.72"/>`,
      breakout: ''
    };
  }

  // 14. habit-redMeat — ROUND 2 COMPLETE REDRAW: Sunlit Herb & Clover Meadow (Sweeping organic herb field + rustic stone wall + distant barn!)
  function sceneRedMeat() {
    const skyId = uid('rm_sky');
    return {
      theme: 'garden', stage: 2,
      defs: `<linearGradient id="${skyId}" x1="120" y1="36" x2="120" y2="124" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#1C68A6"/>
        <stop offset="56%" stop-color="#6AC4F0"/>
        <stop offset="100%" stop-color="#F5FFE0"/>
      </linearGradient>`,
      inside: `
        <rect x="34" y="34" width="172" height="176" fill="url(#${skyId})"/>
        <!-- Sun positioned cleanly upper-left in the trefoil dome -->
        <circle cx="106" cy="76" r="17" fill="#FFF7C4"/>
        <path d="M 130 82 Q 154 74 178 82 Q 156 87 130 86 Z" fill="#FFFFFF" opacity="0.58"/>
        <!-- Sweeping sunlit green pastoral valley hills -->
        <path d="M 34 128 Q 84 96 138 122 Q 172 106 206 126 L 206 172 L 34 172 Z" fill="#4AE072"/>
        <!-- Small distant sunlit herb-drying stone cottage on the right meadow ridge -->
        <rect x="148" y="106" width="22" height="18" fill="#FFF2D4"/>
        <polygon points="144,106 159,95 174,106" fill="#B55B34"/>
        <rect x="156" y="113" width="5" height="9" fill="#593520"/>
        <!-- Midground rolling clover meadow & dry-stone field wall -->
        <path d="M 34 142 Q 94 120 154 144 Q 182 134 206 142 L 206 210 L 34 210 Z" fill="#239E52"/>
        <path d="M 38 148 Q 98 134 152 150 Q 178 144 202 150 L 202 158 Q 178 152 152 158 Q 98 142 38 156 Z" fill="#DED4B6"/>
        <path d="M 38 154 Q 98 140 152 156 Q 178 150 202 156 L 202 160 L 38 160 Z" fill="#8C8063"/>
        <!-- Deep lush foreground herb slope -->
        <path d="M 34 166 Q 112 148 206 168 L 206 210 L 34 210 Z" fill="#136B37"/>
        <path d="M 34 184 Q 124 168 206 186 L 206 210 L 34 210 Z" fill="#0C4523"/>
        <!-- Organic parallel breeze sweep of blooming meadow herbs, lavender & chamomile (zero crossing X!) -->
        <path d="M 66 208 Q 72 174 86 140" fill="none" stroke="#8BF5A4" stroke-width="3.4" stroke-linecap="round"/>
        <path d="M 94 208 Q 104 174 118 142" fill="none" stroke="#A8FFBC" stroke-width="3.6" stroke-linecap="round"/>
        <path d="M 126 208 Q 134 180 148 152" fill="none" stroke="#7BF09A" stroke-width="3.2" stroke-linecap="round"/>
        <path d="M 156 208 Q 164 184 174 164" fill="none" stroke="#8BF5A4" stroke-width="2.8" stroke-linecap="round"/>
        <!-- Sculpted lavender/sage blossom spires & golden chamomile accents -->
        <ellipse cx="86" cy="140" rx="5.5" ry="9" fill="#C9B3FF" transform="rotate(20 86 140)"/>
        <ellipse cx="81" cy="150" rx="4.5" ry="7.5" fill="#A48CFF" transform="rotate(18 81 150)"/>
        <ellipse cx="118" cy="142" rx="6" ry="10" fill="#DDD0FF" transform="rotate(18 118 142)"/>
        <ellipse cx="113" cy="152" rx="4.8" ry="8" fill="#B59CFF" transform="rotate(16 113 152)"/>
        <circle cx="148" cy="152" r="6.8" fill="#FFE06B"/>
        <circle cx="148" cy="152" r="3" fill="#FFF7D4"/>
        <circle cx="174" cy="164" r="5.5" fill="#FFE06B"/>
        <circle cx="66" cy="168" r="5.2" fill="#FFF3B8"/>
        <!-- Lush curving foreground herb leaves grounding the slope -->
        <path d="M 98 190 C 80 182 72 172 74 164 C 86 168 94 178 98 190 Z" fill="#46E372"/>
        <path d="M 134 188 C 148 178 160 174 168 176 C 158 186 146 190 134 188 Z" fill="#63F089"/>`,
      breakout: `
        <g>
          <!-- Crisp three-leaf sunlit clover crown nestled cleanly onto the trefoil apex -->
          <circle cx="112" cy="24" r="6.8" fill="#30D158" stroke="#082414" stroke-width="1.6"/>
          <circle cx="128" cy="24" r="6.8" fill="#63F089" stroke="#082414" stroke-width="1.6"/>
          <circle cx="120" cy="15" r="6.8" fill="#8BF5A4" stroke="#082414" stroke-width="1.6"/>
          <circle cx="120" cy="22" r="3" fill="#FFF0A6"/>
        </g>`
    };
  }

  // 15. habit-processedMeat — ROUND 2 REDRAW: Fresh Harvest Farmhouse Window (Lower oak sill, fuller basket, sunlit farmstead beyond!)
  function sceneProcessedMeat() {
    const skyId = uid('pm_sky');
    return {
      theme: 'cedar', stage: 3,
      defs: `<linearGradient id="${skyId}" x1="120" y1="56" x2="120" y2="144" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#1E68AD"/>
        <stop offset="56%" stop-color="#6AC4F0"/>
        <stop offset="100%" stop-color="#FFF5D4"/>
      </linearGradient>`,
      inside: `
        <rect x="46" y="56" width="148" height="154" fill="url(#${skyId})"/>
        <circle cx="154" cy="90" r="16" fill="#FFE899"/>
        <!-- Sunlit orchard hills & distant whitewashed farmstead through the open window -->
        <path d="M 46 138 Q 92 108 144 130 Q 172 118 194 128 L 194 184 L 46 184 Z" fill="#2BA656"/>
        <!-- Tiny warm sunlit stone farmstead on left ridge -->
        <rect x="64" y="114" width="24" height="18" fill="#FFF4DC"/>
        <polygon points="61,114 76,104 91,114" fill="#C94E28"/>
        <path d="M 46 152 Q 112 134 194 154 L 194 186 L 46 186 Z" fill="#1B7D40"/>
        <!-- Lower warm oak window sill (no dead empty brown slab!) -->
        <rect x="46" y="180" width="148" height="30" fill="#6E3818"/>
        <rect x="46" y="176" width="148" height="7" fill="#E6AB66"/>
        <!-- Abundant fresh whole earth-grown harvest in a sturdy woven willow basket resting on the sill! -->
        <!-- Tall leafy herb & green tops -->
        <path d="M 96 152 C 84 128 84 108 98 96 C 108 112 108 134 96 152 Z" fill="#30D158"/>
        <path d="M 114 150 C 110 122 116 102 130 92 C 134 112 130 132 114 150 Z" fill="#63F089"/>
        <path d="M 134 152 C 146 132 160 120 170 120 C 162 136 150 148 134 152 Z" fill="#22A852"/>
        <!-- Distinct whole unprocessed foods: crimson heirloom tomato, deep plum-purple beet/aubergine & sunlit golden squash -->
        <circle cx="90" cy="152" r="15" fill="#FF5032"/>
        <ellipse cx="85" cy="147" rx="3.8" ry="5.5" fill="#FF9E7A" transform="rotate(-18 85 147)"/>
        <circle cx="146" cy="150" r="16" fill="#FFB833"/>
        <ellipse cx="142" cy="144" rx="4" ry="5.8" fill="#FFF0A8" transform="rotate(-15 142 144)"/>
        <circle cx="118" cy="154" r="14.5" fill="#8C368E"/>
        <ellipse cx="113" cy="148" rx="3.8" ry="5.2" fill="#D188D4" transform="rotate(-16 113 148)"/>
        <!-- Deep sculpted woven basket sitting firmly on the sill -->
        <path d="M 68 156 L 172 156 L 158 190 Q 156 196 146 196 L 94 196 Q 84 196 82 190 Z" fill="#C47D3B" stroke="#4D2510" stroke-width="1.6"/>
        <path d="M 68 156 L 172 156 L 170 165 L 70 165 Z" fill="#E8AC60"/>
        <line x1="74" y1="174" x2="166" y2="174" stroke="#854B1D" stroke-width="2.4"/>
        <line x1="79" y1="184" x2="161" y2="184" stroke="#854B1D" stroke-width="2.4"/>
        <line x1="100" y1="165" x2="104" y2="195" stroke="#854B1D" stroke-width="2"/>
        <line x1="120" y1="165" x2="120" y2="195" stroke="#854B1D" stroke-width="2"/>
        <line x1="140" y1="165" x2="136" y2="195" stroke="#854B1D" stroke-width="2"/>`,
      breakout: `
        <g>
          <path d="M 150 44 C 166 28 186 24 202 31 C 188 42 170 46 150 44 Z" fill="#30D158" stroke="#0B2916" stroke-width="1.6"/>
          <path d="M 176 44 C 192 34 208 36 218 45 C 204 51 188 51 176 44 Z" fill="#8BF5A4" stroke="#0B2916" stroke-width="1.5"/>
          <circle cx="176" cy="40" r="4" fill="#FF5838" stroke="#240D08" stroke-width="1.3"/>
        </g>`
    };
  }

  // 16. habit-alcohol — ROUND 2 POLISH: Evening Terrace with a Carafe of Water (Stone balustrade arches + fuller crescent nestled onto pergola!)
  function sceneAlcohol() {
    const skyId = uid('al_sky');
    const waterId = uid('al_wat');
    return {
      theme: 'twilight', stage: 3,
      defs: `
        <linearGradient id="${skyId}" x1="120" y1="46" x2="120" y2="152" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#110E33"/>
          <stop offset="54%" stop-color="#3C3280"/>
          <stop offset="86%" stop-color="#B06878"/>
          <stop offset="100%" stop-color="#FFB97A"/>
        </linearGradient>
        <linearGradient id="${waterId}" x1="112" y1="128" x2="112" y2="174" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#B8F6FF"/>
          <stop offset="100%" stop-color="#32B2DB"/>
        </linearGradient>`,
      inside: `
        <rect x="50" y="46" width="140" height="166" fill="url(#${skyId})"/>
        <circle cx="80" cy="78" r="1.8" fill="#FFF3D4" opacity="0.9"/>
        <circle cx="158" cy="74" r="2" fill="#E8E2FF" opacity="0.9"/>
        <circle cx="144" cy="92" r="1.4" fill="#FFF3D4" opacity="0.75"/>
        <!-- Silhouetted twilight Tuscan hills & cypresses -->
        <path d="M 50 144 Q 90 120 132 138 Q 162 124 190 138 L 190 176 L 50 176 Z" fill="#1E1847"/>
        <path d="M 66 144 Q 70 114 74 144 Z M 168 142 Q 172 110 176 142 Z" fill="#130E30"/>
        <!-- Warm glowing terrace candle lantern on left -->
        <circle cx="76" cy="148" r="17" fill="#FFAA3B" opacity="0.24"/>
        <rect x="70" y="142" width="12" height="18" rx="3" fill="#2A1E3D"/>
        <rect x="72.5" y="145" width="7" height="11" rx="1.5" fill="#FFE285"/>
        <path d="M 68 143 Q 76 135 84 143 Z" fill="#1C142B"/>
        <!-- Stone terrace balustrade ledge with carved Mediterranean arch recesses -->
        <rect x="50" y="166" width="140" height="44" fill="#261F3B"/>
        <path d="M 66 206 L 66 184 A 11 10 0 0 1 88 184 L 88 206 Z M 108 206 L 108 184 A 12 10 0 0 1 132 184 L 132 206 Z M 152 206 L 152 184 A 11 10 0 0 1 174 184 L 174 206 Z" fill="#161126"/>
        <rect x="50" y="162" width="140" height="9" fill="#736394"/>
        <line x1="50" y1="162" x2="190" y2="162" stroke="#E0D1FF" stroke-width="1.5" opacity="0.52"/>
        <!-- Soft warm lantern reflection along left ledge -->
        <ellipse cx="78" cy="166" rx="16" ry="2.2" fill="#FFD980" opacity="0.4"/>
        <!-- HERO: Luminous Clear Glass Carafe of Pure Sparkling Water -->
        <path d="M 101 98 L 125 98 L 121 117 C 134 127 136 158 128 166 L 98 166 C 90 158 92 127 105 117 Z" fill="#E0FAFF" opacity="0.90" stroke="#182C4A" stroke-width="2" stroke-linejoin="round"/>
        <path d="M 97 131 Q 113 127 129 131 C 134 146 133 160 127 165 L 99 165 C 93 160 92 146 97 131 Z" fill="url(#${waterId})"/>
        <ellipse cx="113" cy="131" rx="15" ry="3.2" fill="#FFFFFF" opacity="0.88"/>
        <path d="M 103 121 C 98 131 98 152 102 160" fill="none" stroke="#FFFFFF" stroke-width="3.2" stroke-linecap="round" opacity="0.90"/>
        <!-- Fresh mint leaf & lemon crescent floating in the crystal water -->
        <path d="M 110 152 C 106 144 108 138 114 136 C 118 142 116 148 110 152 Z" fill="#46E878"/>
        <path d="M 118 154 A 6.5 6.5 0 0 1 124 144 L 122 152 Z" fill="#FFE670"/>
        <!-- Companion clear water tumbler glass -->
        <path d="M 142 140 L 164 140 L 161 166 L 145 166 Z" fill="#E5FAFF" opacity="0.90" stroke="#182C4A" stroke-width="1.8" stroke-linejoin="round"/>
        <path d="M 144 148 L 162 148 L 160 165 L 146 165 Z" fill="#5ED8F5"/>
        <line x1="147" y1="144" x2="148" y2="161" stroke="#FFFFFF" stroke-width="2.2" stroke-linecap="round" opacity="0.88"/>`,
      breakout: `
        <g>
          <!-- Fuller luminous crescent moon & crisp evening star nestled harmoniously over the pergola crown -->
          <path d="M 116 9 A 14.5 14.5 0 1 0 134 27 A 10.5 10.5 0 1 1 116 9 Z" fill="#FFF2BD" stroke="#1A1538" stroke-width="1.8" stroke-linejoin="round"/>
          <path d="M 150 15 L 152.2 20.5 L 157.8 22.8 L 152.2 25 L 150 30.5 L 147.8 25 L 142.2 22.8 L 147.8 20.5 Z" fill="#EFEAFF" stroke="#1A1538" stroke-width="1.2"/>
        </g>`
    };
  }

  // =========================================================================
  // DISPATCHER & EXPORT
  // =========================================================================
  const BUILDERS = {
    firstFullWeek:         () => sceneFirstFullWeek(),
    days30:                () => sceneConservatory(false),
    days100:               () => sceneConservatory(true),
    goodWeek:              () => sceneMarketSquare(false),
    goodMonth:             () => sceneMarketSquare(true),
    'habit-vegetables':    () => sceneVegetables(),
    'habit-fruit':         () => sceneFruit(),
    'habit-wholeGrains':   () => sceneWholeGrains(),
    'habit-nutsLegumes':   () => sceneNutsLegumes(),
    'habit-fishOmega3':    () => sceneFishOmega3(),
    'habit-freeSugar':     () => sceneFreeSugar(),
    'habit-satFat':        () => sceneSatFat(),
    'habit-sodium':        () => sceneSodium(),
    'habit-redMeat':       () => sceneRedMeat(),
    'habit-processedMeat': () => sceneProcessedMeat(),
    'habit-alcohol':       () => sceneAlcohol()
  };

  function renderFoodMedal(id, { earned = true, size = 112 } = {}) {
    const item = FOOD.find(f => f.id === id);
    if (!item) {
      throw new Error(`Unknown food badge id: ${id}`);
    }
    const built = earned ? BUILDERS[id]() : { theme: 'unearned', stage: 0, inlay: false };
    return composeMedal({
      shapeKey: item.shape,
      themeKey: built.theme,
      stage: built.stage,
      inlay: Boolean(built.inlay),
      ariaLabel: item.name,
      earned,
      size,
      sceneFn: () => (earned ? built : buildUnearnedScene(id))
    });
  }

  const api = { FOOD, renderFoodMedal };
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = api;
  } else {
    window.FoodArt = api;
    window.BadgeArt = Object.assign(window.BadgeArt || {}, api);
  }
})();
