---
title: "J-b and J-c: flip the ssh jump holder to the bastion, with a stacked drain back to web-1"
date: 2026-12-08
slug: feat-jump-holder-flip-j-b-and-drain-j-c
branch: feat-12867-jump-b-flip
issue: 12867
---

# J-b and J-c: flip the ssh jump holder to the bastion, with a stacked drain back to web-1

## Overview

The last two of the four PRs the jump move of the web-1 retirement (#12867, epic #9421, ADR-327) was split into.
J-b changes the committed jump holder from web-1 to the bastion; J-c, stacked on J-b, changes it back and must be
open and green before J-b merges. J-a (draft PR #13684) builds the variable, the generator, the pin and the gates
these two PRs flip; J-log (#13671, merged 350ec081bb) is already booted on the bastion.
