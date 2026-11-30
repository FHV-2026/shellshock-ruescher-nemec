import { expect } from "chai";
import hre from "hardhat";

const { ethers, networkHelpers } = await hre.network.connect();

describe("OnChainArtillery - Gas Benchmark", function () {
  let artillery;
  let owner, p1, p2;

  const JOIN_FEE = ethers.parseEther("0.001");
  const COST_STANDARD = ethers.parseEther("0.0002");
  const COST_MORTAR = ethers.parseEther("0.0005");
  const COST_BUNKER_BUSTER = ethers.parseEther("0.0004");

  const WEAPON_STANDARD = 0;
  const WEAPON_MORTAR = 1;
  const WEAPON_BUNKER_BUSTER = 2;

  const gasReport = {};

  async function recordGas(label, txPromise) {
    const tx = await txPromise;
    const receipt = await tx.wait();
    gasReport[label] = receipt.gasUsed.toString();
    return receipt;
  }

  beforeEach(async function () {
    [owner, p1, p2] = await ethers.getSigners();
    artillery = await ethers.deployContract("OnChainArtillery");
    await artillery.waitForDeployment();
  });

  after(function () {
    console.log("\n=== Gas Usage Summary ===");
    console.table(gasReport);
  });

  it("measures createGame, joinGame, and cancelGame gas", async function () {
    await recordGas("createGame", artillery.connect(p1).createGame({ value: JOIN_FEE }));

    await recordGas("joinGame", artillery.connect(p2).joinGame(0, { value: JOIN_FEE }));

    await artillery.connect(p1).createGame({ value: JOIN_FEE });
    await recordGas("cancelGame", artillery.connect(p1).cancelGame(1));
  });

  it("measures fire() gas across weapons (Standard, Mortar, Bunker Buster)", async function () {
    await artillery.connect(p1).createGame({ value: JOIN_FEE });
    await artillery.connect(p2).joinGame(0, { value: JOIN_FEE });

    await recordGas(
      "fire (Standard - P1)",
      artillery.connect(p1).fire(0, 45, 70, WEAPON_STANDARD, {
        value: COST_STANDARD,
      }),
    );

    await recordGas(
      "fire (Mortar - P2)",
      artillery.connect(p2).fire(0, 135, 75, WEAPON_MORTAR, {
        value: COST_MORTAR,
      }),
    );

    await recordGas(
      "fire (Bunker Buster - P1)",
      artillery.connect(p1).fire(0, 50, 65, WEAPON_BUNKER_BUSTER, {
        value: COST_BUNKER_BUSTER,
      }),
    );

    await recordGas(
      "fire (Off-map Miss - P2)",
      artillery.connect(p2).fire(0, 180, 100, WEAPON_STANDARD, {
        value: COST_STANDARD,
      }),
    );
  });

  it("measures full match to KO and withdrawFees gas", async function () {
    await artillery.connect(p1).createGame({ value: JOIN_FEE });
    await artillery.connect(p2).joinGame(0, { value: JOIN_FEE });

    let status = 1; // Active
    let isP1 = true;
    let koReceipt = null;

    while (status === 1) {
      const signer = isP1 ? p1 : p2;
      const g = await artillery.getGame(0);
      const targetCol = isP1 ? Number(g.p2X) : Number(g.p1X);

      // Find an angle/power combo that hits within mortar radius (3 cols) of targetCol
      let chosenAngle = isP1 ? 45 : 135;
      let chosenPower = 70;
      const startAng = isP1 ? 30 : 110;
      const endAng = isP1 ? 70 : 150;

      for (let a = startAng; a <= endAng; a += 5) {
        let foundHit = false;
        for (let p = 50; p <= 100; p += 5) {
          // Simulate off-chain via eth_call by inspecting the ShotFired log on a snapshot,
          // or find any power that lands near targetCol
          const snap = await networkHelpers.takeSnapshot();
          const simTx = await artillery
            .connect(signer)
            .fire(0, a, p, WEAPON_MORTAR, { value: COST_MORTAR });
          const simReceipt = await simTx.wait();
          const parsed = simReceipt.logs
            .map((l) => {
              try {
                return artillery.interface.parseLog(l);
              } catch {
                return null;
              }
            })
            .find((e) => e && e.name === "ShotFired");
          await snap.restore();

          if (
            parsed &&
            parsed.args.hitMap &&
            Math.abs(Number(parsed.args.impactX) - targetCol) <= 2
          ) {
            chosenAngle = a;
            chosenPower = p;
            foundHit = true;
            break;
          }
        }
        if (foundHit) break;
      }

      const tx = await artillery
        .connect(signer)
        .fire(0, chosenAngle, chosenPower, WEAPON_MORTAR, { value: COST_MORTAR });
      const receipt = await tx.wait();

      const updated = await artillery.getGame(0);
      status = Number(updated.status);
      if (status === 2) {
        koReceipt = receipt;
      }

      isP1 = !isP1;
      if (Number(updated.turnCount) > 30) break;
    }

    expect(koReceipt).to.not.be.null;
    gasReport["fire (KO + Payout)"] = koReceipt.gasUsed.toString();

    await recordGas("withdrawFees", artillery.connect(owner).withdrawFees());
  });

  it("measures claimTimeoutWin gas", async function () {
    await artillery.connect(p1).createGame({ value: JOIN_FEE });
    await artillery.connect(p2).joinGame(0, { value: JOIN_FEE });

    await networkHelpers.mine(26);

    await recordGas("claimTimeoutWin", artillery.connect(p2).claimTimeoutWin(0));
  });
});
