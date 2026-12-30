---
title: "fix: stop shared counters from making unrelated PRs conflict"
date: 2026-12-30
slug: fix-shared-counters-merge-conflicts
branch: feat-one-shot-shared-counters-merge-conflicts
issue: 14976
---

## Overview

Two pull requests that have nothing in common still conflict when both must edit the same line that holds a computed value: a table header field, or the exact total in a test. This plan removes those lines and keeps the protection they gave.
