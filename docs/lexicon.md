# Lexicon

## Guides

- Navigation node: a declared shell tab, sub-tab, page or sub-page, present while its content loads. Steps name their node in `guide_navigation.dart`.
- Hop: one real navigation action toward a step, using Back, a shell tab, a sub-tab or a page entry.
- Layout sibling: the previous or next unit in the target's enclosing vertical layout. Transforms and viewport clipping preserve this relation.
- Placeholder: replacement text bars, an empty ring track or a muted plot sine, painted over the existing surface. Icons, images and card titles keep their source paint.
- Unscoped guide content: a page-wide selector, such as every pressable row. It does not identify a particular control on a neighbouring step.

## Sleep staging

- Staging provenance: a night's requested method, effective method and observed seconds that retained the original labels after an HMM abstention. `hmm_cardio` means HMM and cardio both contributed; `hmm_vendor_staged` means HMM and a paired device both contributed. An absent field means unknown; it does not mean cardio or zero fallback. Avoid calling the requested method the effective method.

## Loading

- Refresh outcome: how one `DetailLoad.refresh` call ended. Loaded: this read published its value. Superseded: a newer request replaced it, or the screen's model was disposed, so it published nothing. Failed: this read failed and published the failure. Code after the await acts only on the outcome it needs.
- Loading motion: how one region shows its load (`LoadMotion`). Text takes the usual one: a placeholder, which fades out before the value fades in. A ring's keeps the ring on screen and starts its arc on the frame the text beside it starts to fade in. Both use the same timers.

## Day persistence

- Finalized day result means a stored day and algorithm version protected from ordinary replacement. The lock belongs to that pair. The writer checks the requested exception in the same transaction as the write.
- Import snapshot means a vendor summary or a day derived from a raw export. A measured band day survives import. A later raw export can complete a prior raw snapshot when its data extends further.

## Ring dials

- Ring dial: the one moving ring (`RingDial`), used on Home, the Steps rings and the Recovery ring. It owns its loading region.
- Reading: what was measured for one day, as a dial draws it: sweep, hue and sleep stages. A reading with no value draws no arc. `RingReading` carries the day's plan beside it.
- Plan: the day's target on a dial, not something measured. It has two parts, the tick and the zone. It stays when the arc goes, dimmed while another day is read.
- Tick: the short line across the ring at the value to aim for.
- Zone: the thin arc along the ring over the target range, drawn only where the reading's arc has not reached. A plan with no range has none.
- Centre: the mark in the middle of a dial, such as Recovery's battery. It says what the dial is about, takes the arc's hue, and never becomes a placeholder.
- Trace: the mark a changed arc leaves between where it was and where it is now. It fades once the arc has slowed.
- Ghost: the trace of an arc that got shorter: the lost part, in its own hue at half opacity. The part a longer arc gained is a lighter shade instead, and is not a ghost.
- Handoff: the placeholder ring turning into the dial's track when its value arrives, from the ink on screen to the settled colour.
## Small stores

- Step: what a small write did. Done, already done or failed. A failure is never reported as already done.
- Claim: the right to do one thing once, held under a feature and a key until its own end time, at most 14 days. It never leaves the phone.
- Zone span: the time from one recorded change of the phone's time zone or offset to the next. Its row holds the start.
- Erase mark: the record that one alarm, note or moment was deleted, with the time. It travels in backups, and a restore skips older copies of the item. If the phone's clock was ahead when the item was edited, an older copy can still come back after the clock is corrected.
- Unreadable row: a stored row whose own contents cannot be decoded. It stays in its table and is listed until the wearer erases it.
