// 4 Distinct, Collision-Verified Spatial Floor Layouts for the 5.8 x 5.8 Room
// Floor spans x in [-2.85, +2.85], z in [-2.85, +2.85].
// Back wall interior at z = -2.84; left wall interior at x = -2.84 (window sill protrudes to x = -2.62 at y = 1.08..1.15).

export const ROOM_LAYOUTS = {
  classic_studio: {
    desk: { pos: [0.74, 0, -2.26], rotY: 0, footprint: [2.16, 0.96] },
    deskChair: { model: 'chair_B_wood', pos: [0.60, 0, -1.22], rotY: Math.PI + 0.36, scale: 0.84, footprint: [0.64, 0.70] },
    primaryCabinet: { model: 'cabinet_medium', pos: [-1.62, 0, -2.42], rotY: 0, scale: 0.78, topY: 0.78, footprint: [1.56, 0.78] },
    secondaryCabinet: null,
    seating: { model: 'armchair_pillows', pos: [-1.92, 0, 1.12], rotY: 1.08, scale: 0.76, footprint: [1.26, 1.22] },
    floorLamp: { pos: [-2.36, 0, 2.24], scale: 0.80, footprint: [0.76, 0.76] },
    sideTable: { style: 'round', pos: [-1.08, 0, 2.18], rotY: 0.38, topY: 0.565, footprint: [0.78, 0.78] },
    whaleZone: {
      rugPos: [0.28, 0.012, 0.90],
      rugSize: [2.66, 1.98],
      nestPos: [0.28, 0.025, 0.88],
      whaleRotY: 0.42,
      moonPos: [-0.68, 0.02, 1.48],
      moonRotY: 0.45,
      footprint: [1.72, 1.72],
    },
    plantSlot: { pos: [2.28, 0, -0.42], rotY: -0.35, scale: 0.92, footprint: [0.88, 0.88] },
    heroTabletopSlot: { pos: [-1.74, 0.78, -2.40], rotY: 0.08 },
    heroFloorSlot: { pos: [2.18, 0, 1.82], rotY: -0.25, footprint: [0.84, 0.84] },
    frameOnCabinet: { pos: [-1.04, 0.78, -2.36], rotY: -0.35, scale: 0.60 },
    wallShelves: [
      { model: 'shelf_B_large_decorated', pos: [-1.54, 1.82, -2.86], scale: 0.76 },
    ],
    terrariumPos: [-0.98, 2.02, -2.56],
    starBoxPos: [2.30, 2.28, -2.84],
    polaroidLine: { p0: [-2.46, 3.38, -2.84], p1: [-0.32, 3.34, -2.84] },
    cameras: {
      overview: { pos: [8.3, 6.08, 8.3], target: [-0.04, 1.32, 0.04], fov: 31 },
      whale: { pos: [2.28, 1.66, 2.98], target: [0.24, 0.44, 0.90], fov: 30 },
      desk: { pos: [2.16, 2.24, 0.46], target: [0.68, 1.24, -2.02], fov: 32 },
      wall: { pos: [0.55, 2.42, 3.05], target: [0.35, 1.88, -2.55], fov: 34 },
      plaque: { pos: [1.05, 0.30, 8.25], target: [-0.04, -0.26, 3.28], fov: 22 },
      rear360: { pos: [-8.8, 4.55, 5.45], target: [-1.45, 1.72, 0.35], fov: 33 },
    },
  },

  window_desk: {
    // Desk runs along the left window wall (monitors face +X toward camera, cleanly 0.08 in front of sill)
    desk: { pos: [-2.06, 0, -0.15], rotY: Math.PI / 2, footprint: [0.96, 2.16] },
    deskChair: { model: 'chair_A', pos: [-1.02, 0, -0.06], rotY: -Math.PI / 2 + 0.28, scale: 0.82, footprint: [0.66, 0.64] },
    primaryCabinet: { model: 'cabinet_small', pos: [2.08, 0, -2.38], rotY: 0, scale: 0.80, topY: 0.80, footprint: [0.80, 0.80] },
    secondaryCabinet: null,
    seating: { model: 'couch_pillows', pos: [0.06, 0, -2.26], rotY: 0, scale: 0.74, footprint: [2.22, 1.16] },
    floorLamp: { pos: [-2.22, 0, -2.22], scale: 0.80, footprint: [0.76, 0.76] },
    sideTable: { style: 'round', pos: [-2.22, 0, 2.22], rotY: 0.45, topY: 0.565, footprint: [0.78, 0.78] },
    whaleZone: {
      rugPos: [0.98, 0.012, 1.05],
      rugSize: [2.52, 1.92],
      nestPos: [0.98, 0.025, 1.05],
      whaleRotY: -0.35,
      moonPos: [-0.02, 0.02, 1.66],
      moonRotY: 0.55,
      footprint: [1.72, 1.72],
    },
    plantSlot: { pos: [2.26, 0, -0.68], rotY: -0.45, scale: 0.90, footprint: [0.88, 0.88] },
    heroTabletopSlot: { pos: [2.08, 0.80, -2.38], rotY: -0.18 },
    heroFloorSlot: { pos: [-1.06, 0, 1.60], rotY: 0.58, footprint: [0.84, 0.84] },
    frameOnCabinet: null,
    wallShelves: [
      { model: 'shelf_B_large_decorated', pos: [0.06, 2.02, -2.86], scale: 0.76 },
    ],
    terrariumPos: [0.64, 2.22, -2.56],
    starBoxPos: [2.15, 2.30, -2.84],
    polaroidLine: { p0: [-2.45, 3.38, -2.84], p1: [-0.35, 3.34, -2.84] },
    cameras: {
      overview: { pos: [8.3, 6.08, 8.3], target: [-0.04, 1.32, 0.04], fov: 31 },
      whale: { pos: [2.72, 1.68, 3.24], target: [0.95, 0.44, 1.05], fov: 30 },
      desk: { pos: [1.28, 2.15, 1.48], target: [-2.02, 1.24, -0.15], fov: 32 },
      wall: { pos: [0.65, 2.42, 3.15], target: [0.35, 1.92, -2.55], fov: 34 },
      plaque: { pos: [1.05, 0.30, 8.25], target: [-0.04, -0.26, 3.28], fov: 22 },
      rear360: { pos: [-8.8, 4.55, 5.45], target: [-1.45, 1.72, 0.35], fov: 33 },
    },
  },

  cozy_loft: {
    // 2-seater sofa & low wooden coffee table anchor the window lounge; desk tucks back-right
    desk: { pos: [0.94, 0, -2.26], rotY: 0, footprint: [2.16, 0.96] },
    deskChair: { model: 'chair_A', pos: [0.84, 0, -1.24], rotY: Math.PI + 0.28, scale: 0.82, footprint: [0.64, 0.66] },
    primaryCabinet: { model: 'cabinet_medium', pos: [-1.62, 0, -2.42], rotY: 0, scale: 0.78, topY: 0.78, footprint: [1.56, 0.78] },
    secondaryCabinet: null,
    seating: { model: 'couch_pillows', pos: [-2.18, 0, 0.20], rotY: Math.PI / 2, scale: 0.72, footprint: [1.14, 2.16] },
    floorLamp: { pos: [-2.28, 0, 2.08], scale: 0.80, footprint: [0.76, 0.76] },
    sideTable: { style: 'low_kaykit', pos: [-1.02, 0, 0.20], rotY: Math.PI / 2, scale: 0.48, topY: 0.24, footprint: [0.72, 1.15] },
    whaleZone: {
      rugPos: [0.92, 0.012, 1.18],
      rugSize: [2.46, 1.90],
      nestPos: [0.92, 0.025, 1.18],
      whaleRotY: 0.22,
      moonPos: [-0.08, 0.02, 1.82],
      moonRotY: 0.42,
      footprint: [1.70, 1.70],
    },
    plantSlot: { pos: [2.28, 0, -0.42], rotY: -0.35, scale: 0.90, footprint: [0.88, 0.88] },
    heroTabletopSlot: { pos: [-1.72, 0.78, -2.40], rotY: 0.12 },
    heroFloorSlot: { pos: [-1.18, 0, 2.12], rotY: 0.65, footprint: [0.84, 0.84] },
    frameOnCabinet: { pos: [-1.04, 0.78, -2.36], rotY: -0.32, scale: 0.60 },
    wallShelves: [
      { model: 'shelf_B_small_decorated', pos: [-1.85, 1.88, -2.86], scale: 0.78 },
    ],
    terrariumPos: [-1.35, 2.08, -2.56],
    starBoxPos: [2.36, 2.32, -2.84],
    polaroidLine: { p0: [-2.42, 3.38, -2.84], p1: [-0.24, 3.34, -2.84] },
    cameras: {
      overview: { pos: [8.3, 6.08, 8.3], target: [-0.04, 1.32, 0.04], fov: 31 },
      whale: { pos: [2.66, 1.66, 3.32], target: [0.88, 0.44, 1.18], fov: 30 },
      desk: { pos: [2.32, 2.24, 0.48], target: [0.88, 1.24, -2.02], fov: 32 },
      wall: { pos: [0.55, 2.42, 3.05], target: [0.35, 1.88, -2.55], fov: 34 },
      plaque: { pos: [1.05, 0.30, 8.25], target: [-0.04, -0.26, 3.28], fov: 22 },
      rear360: { pos: [-8.8, 4.55, 5.45], target: [-1.45, 1.72, 0.35], fov: 33 },
    },
  },

  collector_gallery: {
    // Symmetric museum gallery: Star shadowbox + credenza dead center, desk along front-left, armchair right, hero prop beside credenza (zero occlusion of whale!)
    desk: { pos: [-2.10, 0, 1.28], rotY: Math.PI / 2, footprint: [0.96, 2.16] },
    deskChair: { model: 'chair_B_wood', pos: [-1.12, 0, 1.32], rotY: -Math.PI / 2 - 0.16, scale: 0.82, footprint: [0.64, 0.66] },
    primaryCabinet: { model: 'cabinet_medium', pos: [-0.22, 0, -2.42], rotY: 0, scale: 0.80, topY: 0.80, footprint: [1.60, 0.80] },
    secondaryCabinet: { model: 'cabinet_small', pos: [-2.18, 0, -2.38], rotY: 0.22, scale: 0.78, topY: 0.78, footprint: [0.80, 0.80] },
    seating: { model: 'armchair_pillows', pos: [2.02, 0, -0.96], rotY: -0.82, scale: 0.74, footprint: [1.22, 1.18] },
    floorLamp: { pos: [2.36, 0, -2.36], scale: 0.80, footprint: [0.76, 0.76] },
    sideTable: { style: 'round', pos: [2.20, 0, 0.34], rotY: -0.45, topY: 0.565, footprint: [0.78, 0.78] },
    whaleZone: {
      rugPos: [0.52, 0.012, 0.88],
      rugSize: [2.36, 1.84],
      nestPos: [0.52, 0.025, 0.88],
      whaleRotY: 0.20,
      moonPos: [-0.42, 0.02, 1.54],
      moonRotY: 0.48,
      footprint: [1.68, 1.68],
    },
    plantSlot: { pos: [-2.18, 0, -0.96], rotY: 0.55, scale: 0.88, footprint: [0.86, 0.86] },
    heroTabletopSlot: { pos: [-0.22, 0.80, -2.40], rotY: 0.0 },
    heroFloorSlot: { pos: [1.28, 0, -2.32], rotY: 0.22, footprint: [0.80, 0.80] },
    frameOnCabinet: { pos: [-2.18, 0.78, -2.38], rotY: 0.35, scale: 0.62 },
    wallShelves: [
      { model: 'shelf_B_small_decorated', pos: [-1.72, 2.08, -2.86], scale: 0.76 },
      { model: 'shelf_B_small_decorated', pos: [1.72, 2.08, -2.86], scale: 0.76 },
    ],
    terrariumPos: [-1.36, 2.28, -2.56],
    starBoxPos: [-0.02, 2.34, -2.84],
    polaroidLine: { p0: [-2.42, 3.40, -2.84], p1: [-0.72, 3.36, -2.84] },
    cameras: {
      overview: { pos: [8.3, 6.08, 8.3], target: [-0.04, 1.32, 0.04], fov: 31 },
      whale: { pos: [2.34, 1.68, 2.98], target: [0.52, 0.44, 0.88], fov: 30 },
      desk: { pos: [1.22, 2.18, 2.86], target: [-2.05, 1.24, 1.28], fov: 32 },
      wall: { pos: [0.0, 2.42, 3.20], target: [-0.02, 1.92, -2.55], fov: 34 },
      plaque: { pos: [1.05, 0.30, 8.25], target: [-0.04, -0.26, 3.28], fov: 22 },
      rear360: { pos: [-8.8, 4.55, 5.45], target: [-1.45, 1.72, 0.35], fov: 33 },
    },
  },
};

/**
 * Validates that no floor-level furniture AABBs overlap or breach the room walls.
 * Returns `{ ok: boolean, issues: string[] }`.
 */
export function validateAllLayouts() {
  const issues = [];
  const BOUND = 2.86;

  for (const [name, lay] of Object.entries(ROOM_LAYOUTS)) {
    const boxes = [];
    const pushBox = (id, pos, fp) => {
      if (!pos || !fp) return;
      const [cx, , cz] = pos;
      const hw = fp[0] / 2;
      const hd = fp[1] / 2;
      const box = { id, minX: cx - hw, maxX: cx + hw, minZ: cz - hd, maxZ: cz + hd };
      if (box.minX < -BOUND || box.maxX > BOUND || box.minZ < -BOUND || box.maxZ > BOUND) {
        issues.push(`${name}.${id} out of bounds: [${box.minX.toFixed(2)}..${box.maxX.toFixed(2)}, ${box.minZ.toFixed(2)}..${box.maxZ.toFixed(2)}]`);
      }
      boxes.push(box);
    };

    pushBox('desk', lay.desk.pos, lay.desk.footprint);
    pushBox('deskChair', lay.deskChair.pos, lay.deskChair.footprint);
    pushBox('primaryCabinet', lay.primaryCabinet.pos, lay.primaryCabinet.footprint);
    if (lay.secondaryCabinet) pushBox('secondaryCabinet', lay.secondaryCabinet.pos, lay.secondaryCabinet.footprint);
    pushBox('seating', lay.seating.pos, lay.seating.footprint);
    pushBox('floorLamp', lay.floorLamp.pos, lay.floorLamp.footprint);
    pushBox('sideTable', lay.sideTable.pos, lay.sideTable.footprint);
    pushBox('whaleNest', lay.whaleZone.nestPos, lay.whaleZone.footprint);
    pushBox('moonLamp', lay.whaleZone.moonPos, [0.44, 0.44]);
    pushBox('plantSlot', lay.plantSlot.pos, lay.plantSlot.footprint);
    pushBox('heroFloorSlot', lay.heroFloorSlot.pos, lay.heroFloorSlot.footprint);

    // Also verify moonLamp clears the folded blanket mounted at nestPos + (0.62, 0.54)
    const bx = lay.whaleZone.nestPos[0] + 0.62;
    const bz = lay.whaleZone.nestPos[2] + 0.54;
    const mx = lay.whaleZone.moonPos[0];
    const mz = lay.whaleZone.moonPos[2];
    const moonToBlanket = Math.hypot(mx - bx, mz - bz);
    if (moonToBlanket < 0.72) {
      issues.push(`${name}: moonLamp too close to folded blanket (dist=${moonToBlanket.toFixed(2)} < 0.72)`);
    }

    for (let i = 0; i < boxes.length; i++) {
      for (let j = i + 1; j < boxes.length; j++) {
        const a = boxes[i];
        const b = boxes[j];
        // moonLamp intentionally snuggles just outside the circular knit nest rim (check radial clearance)
        if ((a.id === 'whaleNest' && b.id === 'moonLamp') || (a.id === 'moonLamp' && b.id === 'whaleNest')) {
          const dist = Math.hypot(
            lay.whaleZone.nestPos[0] - lay.whaleZone.moonPos[0],
            lay.whaleZone.nestPos[2] - lay.whaleZone.moonPos[2],
          );
          if (dist < 1.02) {
            issues.push(`${name}: moonLamp clips knit nest (dist=${dist.toFixed(2)} < 1.02)`);
          }
          continue;
        }
        const overlapX = Math.min(a.maxX, b.maxX) - Math.max(a.minX, b.minX);
        const overlapZ = Math.min(a.maxZ, b.maxZ) - Math.max(a.minZ, b.minZ);
        if (overlapX > 0.02 && overlapZ > 0.02) {
          issues.push(`${name}: overlap ${a.id} <-> ${b.id} (${overlapX.toFixed(2)} x ${overlapZ.toFixed(2)})`);
        }
      }
    }
  }

  return { ok: issues.length === 0, issues };
}
