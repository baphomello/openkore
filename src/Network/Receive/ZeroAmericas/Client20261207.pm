package Network::Receive::ZeroAmericas::Client20261207;

use strict;
use base qw(Network::Receive::Zero);

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new(@_);

	$self->{packet_list}{'0000'} = ['zero_americas_idle'];

	for my $switch (qw(0BC9 0BF2 0C05 0C80)) {
		$self->{packet_list}{$switch} = ['zero_americas_passthrough'];
	}

	return $self;
}

sub zero_americas_idle {}
sub zero_americas_passthrough {}

1;
