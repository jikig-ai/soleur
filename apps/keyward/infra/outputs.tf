# No outputs. Nothing reads this root's state (the deploy watcher hard-codes
# the script name "keyward"), and Guard 3 (main.test.sh) refuses any output so
# no KEK, passphrase or token can ever be emitted from here.
