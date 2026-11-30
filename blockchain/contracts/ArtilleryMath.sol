// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

library ArtilleryMath {
  uint256 internal constant MAP_WIDTH = 32;
  uint256 internal constant SCALE = 10_000;
  int256 internal constant GRAVITY = 980; // Scaled gravity constant

  uint8 internal constant WEAPON_STANDARD = 0;
  uint8 internal constant WEAPON_MORTAR = 1;
  uint8 internal constant WEAPON_BUNKER_BUSTER = 2;

  /// @dev Bit-packed sin lookup table for steps 0..17 (0° to 85° in 5° steps), 14 bits each.
  uint256 private constant SIN_TABLE =
  (uint256(0) << 0) |
(uint256(872) << 14) |
(uint256(1736) << 28) |
(uint256(2588) << 42) |
(uint256(3420) << 56) |
(uint256(4226) << 70) |
(uint256(5000) << 84) |
(uint256(5736) << 98) |
(uint256(6428) << 112) |
(uint256(7071) << 126) |
(uint256(7660) << 140) |
(uint256(8192) << 154) |
(uint256(8660) << 168) |
(uint256(9063) << 182) |
(uint256(9397) << 196) |
(uint256(9659) << 210) |
(uint256(9848) << 224) |
(uint256(9962) << 238);

function sin5(uint8 step) internal pure returns (int256) {
  if (step >= 18) return 10_000;
  return int256((SIN_TABLE >> (uint256(step) * 14)) & 0x3FFF);
}

function trig(uint8 angle) internal pure returns (int256 cosVal, int256 sinVal) {
  uint8 idx = angle / 5;
  if (idx <= 18) {
    sinVal = sin5(idx);
    cosVal = sin5(18 - idx);
  } else {
    uint8 mirrorIdx = 36 - idx;
    sinVal = sin5(mirrorIdx);
    cosVal = -sin5(18 - mirrorIdx);
  }
}

/// @dev Reads column `col` (0..31) from a 256-bit packed terrain (8 bits per col, 2-unit height resolution)
function getHeight(uint256 packedTerrain, uint256 col) internal pure returns (uint256) {
  return ((packedTerrain >> (col << 3)) & 0xFF) << 1;
}

/// @notice Generates a deterministic 32-column heightmap packed into a single uint256 (heights 100..350)
function generateTerrain(uint256 seed) internal pure returns (uint256 packedTerrain) {
  uint256 rand = uint256(keccak256(abi.encodePacked(seed)));
  int256 currentHeight = 200;

  for (uint256 i = 0; i < MAP_WIDTH; ) {
    if (!((i >= 3 && i <= 5) || (i >= 26 && i <= 28))) {
      int256 delta = int256(((rand >> (i * 6)) & 0x3F) % 51) - 25;
      currentHeight += delta;
      if (currentHeight < 100) currentHeight = 100;
      else if (currentHeight > 350) currentHeight = 350;
    }
    // Store height / 2 in 8 bits (0..175), preserving even heights exactly
    packedTerrain |= ((uint256(currentHeight) >> 1) & 0xFF) << (i << 3);
    unchecked {
      ++i;
    }
  }
}

/// @notice Unpacks the 256-bit terrain into a uint16[32] array for view calls
function unpackTerrain(uint256 packedTerrain) internal pure returns (uint16[32] memory terrain) {
  for (uint256 i = 0; i < MAP_WIDTH; ) {
    terrain[i] = uint16(((packedTerrain >> (i << 3)) & 0xFF) << 1);
    unchecked {
      ++i;
    }
  }
}

/// @notice Simulates discrete time steps (dt = 0.2s) directly against the 256-bit packed terrain
function simulateShot(
  uint256 packedTerrain,
  uint8 startX,
  uint8 angle,
  uint8 power,
  int8 wind,
  uint8 weapon
) internal pure returns (bool hitMap, uint8 impactX, uint16 impactY) {
  int256 vx;
  int256 vy;
  {
    (int256 cosA, int256 sinA) = trig(angle);
    int256 speed = weapon == WEAPON_MORTAR
      ? int256(uint256(power)) * 11
      : int256(uint256(power)) * 13;
      vx = (speed * cosA) / int256(SCALE);
      vy = (speed * sinA) / int256(SCALE);
  }

  int256 x = int256(uint256(startX)) * 500 + 250;
  int256 y = (int256(getHeight(packedTerrain, startX)) + 15) * 5;

  for (uint256 step = 0; step < 60; ) {
    x += vx;
    y += vy;

    vx += int256(wind) * 2;
    vy -= GRAVITY / 50;

    if (x < 0 || x >= 16_000) {
      return (false, 0, 0);
    }
    if (y <= 0) {
      return (true, uint8(uint256(x) / 500), 0);
    }

    uint256 col = uint256(x) / 500;
    uint256 unscaledY = uint256(y) / 5;
    if (unscaledY <= getHeight(packedTerrain, col)) {
      return (true, uint8(col), uint16(unscaledY));
    }

    unchecked {
      ++step;
    }
  }

  return (false, 0, 0);
}

/// @notice Deforms packed terrain in-register and returns updated terrain + target/self damage
function applyImpact(
  uint256 packedTerrain,
  uint8 impactX,
  uint8 targetX,
  uint8 shooterX,
  uint8 weapon
) internal pure returns (uint256 updatedTerrain, uint8 targetDamage, uint8 selfDamage) {
  updatedTerrain = packedTerrain;
  uint256 radius = weapon == WEAPON_MORTAR ? 3 : (weapon == WEAPON_BUNKER_BUSTER ? 1 : 2);

  {
    // Stored units are height / 2, so divide crater depth by 2
    uint256 halfDepth = weapon == WEAPON_BUNKER_BUSTER ? 45 : (weapon == WEAPON_MORTAR ? 27 : 17);
    uint256 ix = uint256(impactX);
    uint256 startCol = ix > radius ? ix - radius : 0;
    uint256 endCol = ix + radius < MAP_WIDTH ? ix + radius : MAP_WIDTH - 1;

    for (uint256 c = startCol; c <= endCol; ) {
      uint256 dist = c > ix ? c - ix : ix - c;
      uint256 halfCarve = halfDepth / (dist + 1);
      uint256 shift = c << 3;
      uint256 h = (updatedTerrain >> shift) & 0xFF;
      uint256 newH = h > halfCarve ? h - halfCarve : 0;
      updatedTerrain = (updatedTerrain & ~(uint256(0xFF) << shift)) | (newH << shift);

      unchecked {
        ++c;
      }
    }
  }

  uint256 maxDmg = weapon == WEAPON_MORTAR ? 45 : (weapon == WEAPON_BUNKER_BUSTER ? 40 : 30);

  uint256 targetDist = targetX > impactX ? targetX - impactX : impactX - targetX;
  if (targetDist <= radius) {
    targetDamage = uint8(maxDmg / (targetDist + 1));
  }

  uint256 selfDist = shooterX > impactX ? shooterX - impactX : impactX - shooterX;
  if (selfDist <= radius) {
    selfDamage = uint8(maxDmg / (selfDist + 1));
  }
}
}
