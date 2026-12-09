#!/usr/bin/env perl
use strict;
use warnings;
no warnings 'once';
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Network::Send;
use Network::XKore;
use Network;
use Globals;
use Settings;

{
	package Local::FragmentSocket;
	sub connected { 1 }
	sub recv { $_[1] = shift @{$_[0]{reads}}; return length $_[1] }
	sub send { push @{$_[0]{sent}}, $_[1] }
}
{
	package Local::FragmentNetwork;
	use base 'Network::XKore';
	sub isZeroAmericasMapLogin {
		my ($self, $bytes) = @_;
		push @{$self->{candidates}}, $bytes;
		return $self->SUPER::isZeroAmericasMapLogin($bytes);
	}
	sub DESTROY { }
}

local *Network::XKore::dataWaiting = sub { 1 };
local *Network::XKore::timeOut = sub { 0 };
my @oldFolders = Settings::getTablesFolders();
Settings::setTablesFolders();
my $opcode = pack('v', 0x0436);
for my $profile (qw(ROza ZeroAmericas ROla)) {
	$Globals::masterServer = {serverType => $profile};
	$Globals::messageSender = Network::Send->create(undef, $profile);
	my $net = bless {}, 'Local::FragmentNetwork';
	my $mapping = $Globals::messageSender->{packet_lut}{map_login};
	if ($profile eq 'ROla') {
		is($mapping, '0436', "$profile constructor maps map login");
		ok($net->isZeroAmericasMapLogin($opcode), "$profile recognizes configured mapping");
	} else {
		ok(!defined($mapping), "$profile constructor has no map login mapping without tables");
		TODO: {
			local $TODO = 'Synthetic missing-table configuration: fallback recognition requires a mapping';
			ok($net->isZeroAmericasMapLogin($opcode), "$profile recognizes its fallback without tables");
		}
	}
	is($Globals::messageSender->{packet_lut}{map_login}, $mapping, "$profile recognition preserves the mapping");
}

Settings::setTablesFolders("$RealBin/../../tables");
Settings::addTablesFolders('kRO/ZeroAmericas;kRO/Zero;kRO');
for my $profile (qw(ROza ZeroAmericas)) {
	$Globals::masterServer = {serverType => $profile};
	$Globals::messageSender = Network::Send->create(undef, $profile);
	my $net = bless {}, 'Local::FragmentNetwork';
	is($Globals::messageSender->{packet_lut}{map_login}, '07EC', "$profile configured tables populate map login");
	ok($net->isZeroAmericasMapLogin($opcode), "$profile recognizes its fallback with configured tables");
}

$Globals::masterServer = {serverType => 'ROza'};
$Globals::messageSender = Network::Send->create(undef, 'ROza');
my @bytes = split //, $opcode;
my @frames = map { 'S' . pack('v', length $_) . $_ } @bytes;
my $socket = bless {reads => [@frames], sent => []}, 'Local::FragmentSocket';
my $net = bless {client => $socket, incomingPackets => '', serverPackets => '', clientPackets => ''}, 'Local::FragmentNetwork';
$net->recv for @frames;
is_deeply($socket->{sent}, \@frames, 'bridge chunks are forwarded in order');
TODO: {
	local $TODO = 'Synthetic input only: bridge frames are not packet boundaries, and safe message framing is unproven';
	ok(scalar(grep { $_ eq $opcode } @{$net->{candidates}}), 'split opcode reaches recognition as contiguous input');
}
Settings::setTablesFolders(@oldFolders);
done_testing();
