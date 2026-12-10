package Network::Send::ROza::Client20261207;

use strict;
use base qw(Network::Send::Zero);
use Globals qw($net);
use Log qw(error);

sub sendMove {
    my ($self, $x, $y) = @_;
    if (!$net || !$net->can('sendNativeMove') || !$net->sendNativeMove($x, $y)) {
        error "Native movement is unavailable; no movement packet was sent.\n", 'connection';
        return;
    }
    return 1;
}

1;
