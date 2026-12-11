# PRIME GAME TURBO

**Systemless gaming performance module for Android — by Prime Monir.**

Free Fire Max first. Auto game detection, edge game panel, CPU/GPU boost —
and every change restored exactly when the game exits. That restore is
non-negotiable.

## Status

**Phase 0 — plan + hardware probe only.** No module code, no daemon, no app
yet. The v3.0 Master Prompt is locked; work proceeds phase by phase.

## Contents

- `PRIME-GAMING-MODULE-PLAN-2026-12-11.md` — the full master plan (Bengali,
  technical terms in English): architecture, feature roadmap (P0/P1/P2),
  thermal policy, UI design system ("Graphite & Ivory"), implementation
  phases, and the v1.0.0 release gate.
- `probe/probe.sh` — standalone, strictly **read-only** hardware probe
  (POSIX `sh`, BusyBox/Toybox compatible). Runs 4 phases on the target
  phone (`idle` / `game` / `hios_on` / `charging`) and writes a
  self-contained output bundle. It changes nothing on the device.
- `probe/RUN-ON-KM5.md` — exact commands to run the 4 probe phases on the
  TECNO Spark 40 (KM5) and send the bundle back.

## Target

- TECNO Spark 40 (TECNO KM5) — MediaTek Helio G81, Mali-G52 MC2, Android 15 / HiOS
- Root: KernelSU Next (temporary root, bootloader locked); same codebase
  targets KernelSU, Magisk and APatch
- First game: Free Fire Max (`com.dts.freefiremax`)

## The one rule

System modification is allowed, but **restore on game exit is 1000%
mandatory** — every value changed is snapshotted first and restored exactly
when the game exits, crashes, or the phone reboots. See the plan (§5) for
the snapshot/restore design.

## Links

- Developer: Prime Monir
- Website: https://prime-web.netlify.app/
- WhatsApp: https://chat.whatsapp.com/G3fj286qXSH084ImYzkT5U
- Telegram: https://t.me/Primemonir

## License

GPL-3.0 — see `LICENSE`.
