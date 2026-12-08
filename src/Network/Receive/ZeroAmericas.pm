package Network::Receive::ZeroAmericas;

use strict;
use base qw(Network::Receive::Zero);

sub new {
	my ($class) = @_;
	my $self = $class->SUPER::new(@_);

	# Zero Americas emits a four-byte zero idle record while the map status
	# stream is being initialized. It is a real framed message, but has no
	# state to apply to OpenKore.
	$self->{packet_list}{'0000'} = ['zero_americas_idle'];

	# These fixed-size records are consumed by the game client. Keep their
	# boundaries and pass them through without inventing field semantics.
	for my $switch (qw(0BC9 0BF2 0C05 0C80)) {
		$self->{packet_list}{$switch} = ['zero_americas_passthrough'];
	}

	return $self;
}

sub zero_americas_idle {}
sub zero_americas_passthrough {}

1;
