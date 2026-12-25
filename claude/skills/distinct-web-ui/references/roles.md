# Colour roles and component jobs

## Colour

Choose hues in this order: one **key** hue from the tone decision; **neutrals** tinted slightly
towards it or away from it; one **supporting** hue with a job of its own (a category, pictures, a
second kind of section) if the content needs it; status hues last. About three hues besides the
neutrals is enough. The large areas are nearly neutral; the strongest colour is the rarest.

Build each hue as steps, not as one value. Steps have fixed jobs (after Radix):

| Step | Job |
|---|---|
| 1, 2 | page; quiet surface (sidebar, striped row, footer) |
| 3, 4, 5 | fill of a control or selected row: normal, hover, pressed or selected |
| 6, 7, 8 | line between things; border of a control; focus or strong border |
| 9, 10 | solid: primary button, picture, one deep section; its hover |
| 11, 12 | quiet text; main text |

Write the roles as custom properties, each with a comment: job, step, contrast.

| Role | Rule |
|---|---|
| `--page`, `--surface`, `--surface-2` | visibly different steps; a raised thing is one step away from what it lies on |
| `--text`, `--text-quiet` | 4.5:1 on every surface they lie on |
| `--line`, `--control-line` | separators may be faint; the border of a field or button needs 3:1 |
| `--action`, `--on-action` | the primary action only; each fill has its own text colour and is used with no other |
| `--selected`, `--on-selected` | what is chosen now; not the action colour at full strength |
| `--link` | text that leads somewhere, underlined in running text; never a heading or a fact |
| `--support` | its one job, named |
| `--error`, `--warning`, `--success` | red, amber, green families; only for that state, always with words |
| `--focus` | the focused element and nothing else |

A page may have one deep section in the key hue; then set all roles again for it. Colour is never the
only sign: add a word, weight or shape. Do not judge contrast by eye (hex values without #):

    c() { awk -v a=$1 -v b=$2 'function h(s,i){return index("0123456789abcdef",tolower(substr(s,i,1)))-1}
    function v(s,i, x){x=(h(s,i)*16+h(s,i+1))/255;return x<=.04045?x/12.92:((x+.055)/1.055)^2.4}
    function l(s){return .2126*v(s,1)+.7152*v(s,3)+.0722*v(s,5)}
    BEGIN{p=l(a);q=l(b);if(p<q){t=p;p=q;q=t}printf "%.1f\n",(p+.05)/(q+.05)}'; }; c 1f2a24 f7f5ef

## Components

| The visitor must | Use | Not |
|---|---|---|
| read an explanation | plain text under a heading | card, tinted box |
| look up one record's facts | label and value pairs | table with one row, tiles |
| compare like things | table; on a phone one block per thing, same order | cards of equal size, which make comparing harder |
| browse unlike things | cards: one subject each, with a visible edge | cards for a uniform list |
| do things in order | numbered steps, only if the order is real | steps for a list of features |
| know a state | a short status word, the same words and look in list, record and filter; a quiet tint only on the state someone must act on | a pill on every row, or any fill or outline that could be pressed |
| not miss a consequence | warning with a mark and words, at the point of decision | the look used for ordinary notes |
| know a side fact | quiet text beside the thing | warning, banner |
| hear what just happened | message at the top of the content or beside the field | a colour change alone |
| choose one of a few | radio buttons with whole labels | dropdown; look-alikes that differ in one word |
| choose one of many | select, or search with results | long radio list |
| choose several, or filter | checkboxes; for filters show the count | buttons without a selected state |
| enter something | field with a visible label, sized to the answer | placeholder as label |
| act | button that names everything it does ("Save note and status") | link |
| go somewhere | link | button, unless it starts the main task |

Ranks of action: primary is filled, one per view, and keeps that look wherever the same action returns; secondary is outlined, at most three together;
quiet is underlined text. They differ in fill and border, not in hue alone. In a list, a repeated row
action is secondary or quiet, never a column of primary buttons. Prefer saying what is missing over a
disabled button.

A choice is offered in one place. If a list and the form below both ask for it, make them one control
or let the list fill the form and show the result there.

Sources, paraphrased: [Radix scale steps](https://www.radix-ui.com/colors/docs/palette-composition/understanding-the-scale),
[Material 3 roles](https://github.com/material-components/material-web/blob/main/docs/theming/color.md),
Digital Agency of Japan on [colour](https://design.digital.go.jp/dads/foundations/color/) and
[buttons](https://design.digital.go.jp/dads/components/button/usage/),
GOV.UK on [buttons](https://design-system.service.gov.uk/components/button/),
[tags](https://design-system.service.gov.uk/components/tag/) and
[summary lists](https://design-system.service.gov.uk/components/summary-list/),
NN/g on [colour](https://www.nngroup.com/articles/color-enhance-design/),
[hierarchy](https://www.nngroup.com/articles/visual-hierarchy-ux-definition/) and
[cards](https://www.nngroup.com/articles/cards-component/).
