---
name: distinct-web-ui
description: Use when building, restyling or reviewing the look of a web page, app screen, dashboard, form or component, especially from a short request that names no product, audience or style, or when a design looks generic, templated or AI-made. Also for UIデザイン, 画面を作って, 画面デザイン, LP, ランディングページ, 管理画面, フォーム, 配色, デザインがダサい, AIっぽい, ありきたり. Not for charts alone or copy-only edits.
---

# Distinct web UI

A screen looks made for its product when its tone suits the subject and every component does its usual
job. One clever object repeated everywhere is a theme, not a design.

## 1. How much brand does it need?

Take the first row that fits and tell the user the level in one line.

| What you see | Level | What to do |
|---|---|---|
| a design system, brand guide or finished pages | **follow** | use its fonts, colours and components exactly; steps 3 and 4 only fill gaps |
| a screen staff or signed-in users work in (list, dashboard, settings) | **tool** | the product's name, one typeface decision, neutral surfaces, clarity |
| a page people need rather than choose (public service, application, booking) | **service** | the organisation's name, a type pair, a welcoming tone |
| something people choose (landing page, shop, app, portfolio) | **brand** | also read `references/brand.md` and write the brand core first |

## 2. Whose screen is it?

Read README, package name, sample data, copy, logo. Write one line each: the product and its trade;
who uses it, where, on what device, how often; what they came to do; five words they use themselves.
Put the name and those words on the screen. Invent no customers, numbers, reviews or features.

## 3. Decide colour as a system

Read `references/roles.md`. Before any layout, write at the top of the stylesheet:

1. **Tone**, with a one-line reason from subject, audience and situation: warm or cool, light or
   deep, soft or vivid. Picture the real subject and the reader's mood. If the reason would
   suit any product, or a hue is there only for being unusual, choose again.
2. **Roles** as custom properties: page, raised surface, text, quiet text, line, primary action,
   selection, link, status; each with steps and measured contrast.
3. **Amounts**: which quiet colours cover most, which supports, which is rare.

One colour, one meaning; status colours never decorate. Flat colour plus dark ink is no system: page,
surface, control and data must differ.

## 4. Give every component its job

List what the visitor must understand, compare, choose, enter or do. For each write the component
whose usual job that is (table in `references/roles.md`), why not plain text, and its rank: primary,
secondary or quiet.

- Same job, same look; fact, choice, warning and action are told apart at a glance.
- One primary action per view. Controls keep their usual shape.
- No component as ornament. Data the user cannot change never looks like a control: a state is words,
  tinted only when someone must act.
- A picture has a job too. Often the best is the product at work: a real part, real content, large.
  Else draw the one thing the visitor must judge: to scale, named, in the page's own colours. No
  flat vector scenery or people, the stock look of generated pages; no empty tinted shape, random
  stock or imitated material (brick, paper, tape).
- On a *tool* screen the first row or field starts in the top third of the first screen, on a phone
  in the top half. Special forms replace a cell or column; they never add a block. Navigation and
  tables stay where people expect them.

## 5. Compose and build it whole

Write down, section by section, the page you would make now. For a landing page that is often a
scene, a picker or three steps, a sample story, questions, a closing form. Keep only what the list in
step 4 asks for, by rank; give the first rank most of the room and merge the rest. Then
choose typeface and headline. Use real content, every state (loading, empty, failed, long), phone and
desktop.

## 6. Look, name, fix

Render the full page and open it in pieces at real size: desktop, phone, one unhappy state. No
browser: `nix run nixpkgs#chromium -- --headless --screenshot=out.png --window-size=1440,4000 <url>`.
It stops at 500 px wide; for the phone, shoot a page holding
`<iframe src="<url>" width="390" height="3000">`.

Answer in writing, from the pictures:

1. Name the job of each colour and each component you see. Where does one look do two jobs, or one
   job have two looks?
2. Squint: does what stands out match the ranks?
3. Does the tone say this subject? Cover the name: which other product could use this unchanged?
4. Which are there without a reason: cream ground, near-black with one bright accent, purple
   gradient, small capitals above headings, equal cards, "X. No Y."?
5. Is each later section composed, or a heading and text on a band? Any empty column, stray left
   edge, lone last word, uneven gap, line over 75 characters?
6. What overlaps, is cut off or too faint? Do errors, empty state and footer look finished?

Fix the worst first, render, answer again, at most four rounds; tell the user what is left.

Adapted in part from [impeccable](https://github.com/pbakaus/impeccable) (Apache-2.0).
