---
title: Jump flip evidence (#12867)
date: 2026-12-10
category: operations
tags: [bastion, jump, evidence, cattle]
---

# Jump flip evidence (#12867)

One `JB_ARM_RUN` line per `jump-dial-probe.yml` dispatch with `arm=via-web-2`, at column 0. The grammar and every
field's source are in the header of `scripts/jump-flip-preflight.sh` (JB-EVIDENCE). Lines are printed by
`bash scripts/jump-flip-preflight.sh --record-arm <run_id>` (read-only) and appended by J-b2's PR; hand-typed lines
do not pass, since `--act jb2-merge` re-derives every run-bound field from the run itself. The act reads this file
at J-b2's PR head. The breach runbook (`runbooks/breach-access-log-investigation.md`, "Rehearsal windows") matches
bastion jump lines to the `[started_at, completed_at]` windows recorded here.

JB_ARM_RUN v=1 run_id=48910818094 started_at=2026-12-12T01:08:51Z completed_at=2026-12-12T01:09:57Z verdict=PASS server_id=179612616 boot_id=1a26506b388c459e9209f01360596e27 lock_sha256=20506d46e55a7a55e8b8cfe8d6ab154f07f8845022f3ed4c526e32b938ae532a bastion_pin_sha256=cd278b729d2605d555e0035a3c059ca0da298a9a4a71037f1b35d3a9b393068f web2_pin_sha256=8e647e394c34a629a5c12d53c35c92d37078f57f689dfce44a05a4c05c51f5fd git_data_fp=SHA256:l0VDidKnlit7JrEJgc0IQMC3ha84UfF8x0gd5cfzbbU ci_ssh_fp=SHA256:ehM+F+NvUTNvhP4NWeJ3GVkR+hmTTzOITuazgkeeOyQ
JB_ARM_RUN v=1 run_id=49775339362 started_at=2026-12-16T10:29:09Z completed_at=2026-12-16T10:30:16Z verdict=PASS server_id=181097155 boot_id=8c691f1ce2924867a2a475eb7f73fcc2 lock_sha256=20506d46e55a7a55e8b8cfe8d6ab154f07f8845022f3ed4c526e32b938ae532a bastion_pin_sha256=cd278b729d2605d555e0035a3c059ca0da298a9a4a71037f1b35d3a9b393068f web2_pin_sha256=8e647e394c34a629a5c12d53c35c92d37078f57f689dfce44a05a4c05c51f5fd git_data_fp=SHA256:l0VDidKnlit7JrEJgc0IQMC3ha84UfF8x0gd5cfzbbU ci_ssh_fp=SHA256:VjwwZYu6j5vIZZ+e6yiFn8bR+692SkZwOxZKsnAkrE4
JB_ARM_RUN v=1 run_id=50300875269 started_at=2026-12-18T13:03:02Z completed_at=2026-12-18T13:04:06Z verdict=PASS server_id=181384015 boot_id=d95c20a47c3c4148b5d8f36efb3bd484 lock_sha256=20506d46e55a7a55e8b8cfe8d6ab154f07f8845022f3ed4c526e32b938ae532a bastion_pin_sha256=cd278b729d2605d555e0035a3c059ca0da298a9a4a71037f1b35d3a9b393068f web2_pin_sha256=b6413cacc3d73b629776657eb5276b8eb5038d38ecb2aac64c66a96a25ac62b0 git_data_fp=SHA256:l0VDidKnlit7JrEJgc0IQMC3ha84UfF8x0gd5cfzbbU ci_ssh_fp=SHA256:VjwwZYu6j5vIZZ+e6yiFn8bR+692SkZwOxZKsnAkrE4
JB_ARM_RUN v=1 run_id=51304443196 started_at=2026-12-23T10:02:04Z completed_at=2026-12-23T10:03:01Z verdict=PASS server_id=181384015 boot_id=d95c20a47c3c4148b5d8f36efb3bd484 lock_sha256=20506d46e55a7a55e8b8cfe8d6ab154f07f8845022f3ed4c526e32b938ae532a bastion_pin_sha256=cd278b729d2605d555e0035a3c059ca0da298a9a4a71037f1b35d3a9b393068f web2_pin_sha256=b6413cacc3d73b629776657eb5276b8eb5038d38ecb2aac64c66a96a25ac62b0 git_data_fp=SHA256:0kEWryLKNaV3Zo6cnfGOTuab9dGKgMarqrhw+NpLNG0 ci_ssh_fp=SHA256:VjwwZYu6j5vIZZ+e6yiFn8bR+692SkZwOxZKsnAkrE4
JB_ARM_RUN v=1 run_id=52822221343 started_at=2026-12-30T19:20:29Z completed_at=2026-12-30T19:22:03Z verdict=PASS server_id=183797635 boot_id=439567d4db1040fca9b5715b6a8f78b1 lock_sha256=20506d46e55a7a55e8b8cfe8d6ab154f07f8845022f3ed4c526e32b938ae532a bastion_pin_sha256=cd278b729d2605d555e0035a3c059ca0da298a9a4a71037f1b35d3a9b393068f web2_pin_sha256=7d955ce1b03db4d79e1451481fe4a7f1476b45b6e5740524e6b382ce76efe447 git_data_fp=SHA256:amGDkp2GWvuXlxlxK1P6bmbJBbVJgkWzdRtaasJwhhg ci_ssh_fp=SHA256:VjwwZYu6j5vIZZ+e6yiFn8bR+692SkZwOxZKsnAkrE4
