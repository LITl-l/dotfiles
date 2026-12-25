---
name: web-ui-usability-gaps
description: Use when building, changing or reviewing a web front-end screen or component with text input, a form and its submit button, or a list with search, filters or paging - sign-up, settings, checkout, chat, search pages - including Japanese (IME) input. Also for 使いやすいUI, 使いにくい, ユーザビリティ, フォーム, 入力画面, 一覧画面, 検索, 絞り込み, UIレビュー. Not for visual style alone, charts, or copy-only edits.
---

# Web UI usability gaps

Behaviours that get left out of otherwise careful screens, and missed in reviews of them.
This is an addition to your usual care over loading, errors, forms and deletion, not a
complete list.

**Building or restyling a whole screen: load `frontend-design` too.** Nothing here covers
how it looks.

| When the code... | Build it so | In a review, report |
|---|---|---|
| does work on typing or on an Enter keydown (search as you type, Enter to send or add, live formatting) | Whatever language the product is in, skip events while an IME is composing: `e.isComposing`, and on Enter also `e.keyCode === 229`, which Safari needs. Run once on `compositionend`. A plain `<form>` submit needs no check | Enter that confirms Japanese, Chinese or Korean text also submits; half-typed text is searched |
| disables a submit button until the form is valid | Leave it enabled. On press, say beside each field what is missing and focus the first. Block presses only while a request runs | The user is stopped without being told why |
| filters, searches or pages a list | Keep that state in the URL. Each filter or page change is its own history entry, so Back undoes one change; typing in the search box replaces the current entry | Back leaves the page, or reload loses the filters |

If no row matches, add nothing.

Asked for a threshold, a source, or when to validate (sources disagree)? Read
[sources.md](sources.md).
