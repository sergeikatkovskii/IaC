#!/bin/bash
# Makes the machine ready, once its files are there. Azure's extension runs it (main.tf, set_up),
# so what fails here fails the apply, with these words in it. The next apply runs it again, so
# each step has to bear a second time.
set -euo pipefail

systemctl daemon-reload
# It reads the sign-in file, and refuses to start with a wrong one.
systemctl restart ssh.service

# Now, before a timer could: Azure installs its own sign-in as soon as this ends, and two
# installers at once end in an error. And without a restart, which would cut Azure off in the
# middle: there is no such file.
/opt/way-in/update.sh /no-restart

/opt/way-in/set-up-runner.sh

systemctl enable --now way-in-bastion.timer way-in-update.timer
# From the next start on.
systemctl enable way-in-update-at-start.timer
