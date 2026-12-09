#!/usr/bin/env perl
use strict;
use warnings;
no warnings 'once';
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Network::XKore;
use Network;
use Globals;

{
	package Local::InitSocket;
	sub recv { $_[1] = shift @{$_[0]{reads}}; return length $_[1] }
	sub send { push @{$_[0]{sent}}, $_[1]; return length $_[1] }
}
{
	package Local::InitNetwork;
	use base 'Network::XKore';
	sub serverAlive { 1 }
	sub setState { $Globals::conState = $_[1] }
	sub DESTROY { }
}

local *Network::XKore::dataWaiting;
local *Network::XKore::timeOut;
*Network::XKore::dataWaiting = sub { 1 };
*Network::XKore::timeOut = sub { 0 };
my $payload = pack('v', 0x0436);
my $frame = 'S' . pack('v', length $payload) . $payload;

sub network_for {
	my $socket = bless {reads => [$frame], sent => []}, 'Local::InitSocket';
	my $network = bless {client => $socket, incomingPackets => '', serverPackets => '', clientPackets => '', uninitializedCharacter => 1}, 'Local::InitNetwork';
	return ($network, $socket);
}
sub sender {
	return {packet_lut => {map_login => '0436'}, encryption => {crypt_key_1 => 0x11223344, crypt_key_2 => 3, crypt_key_3 => 5, crypt_key => 0}};
}

$Globals::masterServer = {serverType => 'kRO'};
$Globals::conState = Network::IN_GAME_BUT_UNINITIALIZED();
$Globals::messageSender = sender();
my ($other, $other_socket) = network_for();
$other->serverRecv;
is_deeply($other_socket->{sent}, [$frame], 'other profile forwards the native map-login frame');
is($Globals::messageSender->{encryption}{crypt_key}, 0, 'other profile does not preinitialize the outbound key');
my $native = pack('v', 0);
$other->decryptMessageID(\$native);
is($native, pack('v', 0x55AB), 'other profile initializes the native decoder on its first encrypted message');

for my $profile (qw(ROza ZeroAmericas)) {
	$Globals::masterServer = {serverType => $profile};
	$Globals::conState = Network::IN_GAME_BUT_UNINITIALIZED();
	$Globals::messageSender = sender();
	my ($network, $socket) = network_for();
	$network->serverRecv;
	is_deeply($socket->{sent}, [$frame], "$profile forwards the native map-login frame");
	is($Globals::messageSender->{encryption}{crypt_key}, 0x11223344, "$profile retains its dedicated initialization");
}
done_testing();
