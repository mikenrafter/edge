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

## Day persistence

- Finalized day result means a stored day and algorithm version protected from ordinary replacement. The lock belongs to that pair. The writer checks the requested exception in the same transaction as the write.
- Import snapshot means a vendor summary or a day derived from a raw export. A measured band day survives import. A later raw export can complete a prior raw snapshot when its data extends further.

## Small stores

- Step: what a small write did. Done, already done or failed. A failure is never reported as already done.
- Claim: the right to do one thing once, held under a feature and a key until its own end time, at most 14 days. It never leaves the phone.
- Zone span: the time from one recorded change of the phone's time zone or offset to the next. Its row holds the start.
- Erase mark: the record that one alarm, note or moment was deleted, with the time. It travels in backups, and a restore skips older copies of the item. If the phone's clock was ahead when the item was edited, an older copy can still come back after the clock is corrected.
- Unreadable row: a stored row whose own contents cannot be decoded. It stays in its table and is listed until the wearer erases it.
