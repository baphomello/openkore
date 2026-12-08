package ZeroAmericasProfileTest;

use strict;
use warnings;
use Test::More;
use Misc;
use Network::Receive;
use Network::Send;

sub start {
	subtest 'Zero Americas versioned profiles' => sub {
		my $receive = Network::Receive->create(undef, 'ZeroAmericas');
		my $send = Network::Send->create(undef, 'ZeroAmericas');
		isa_ok($receive, 'Network::Receive::ZeroAmericas::Client20261207');
		isa_ok($receive, 'Network::Receive::Zero');
		isa_ok($send, 'Network::Send::ZeroAmericas::Client20261207');
		isa_ok($send, 'Network::Send::Zero');
		is($receive->{packet_list}{'0000'}[0], 'zero_americas_idle', 'idle handler remains installed');
		for my $switch (qw(0BC9 0BF2 0C05 0C80)) {
			is($receive->{packet_list}{$switch}[0], 'zero_americas_passthrough', "$switch retains its handler");
		}
		is($send->{packet_lut}{token_login}, '0825', 'Zero send mapping is inherited');
		done_testing();
	};
}

1;
