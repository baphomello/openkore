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
	package Local::ReceiveSocket;
	sub send { push @{$_[0]{sent}}, $_[1]; return length $_[1] }
	sub recv { $_[1] = shift @{$_[0]{reads}}; return length $_[1] }
}
{
	package Local::ReceiveKore;
	use base 'Network::XKore';
	sub clientAlive { 1 }
	sub serverAlive { 1 }
	sub setState { $Globals::conState = $_[1] }
	sub initializeMessageIDEncryption { }
}

sub frame { my ($type, $payload) = @_; return $type . pack('v', length $payload) . $payload }
sub new_kore {
	my (@reads) = @_;
	my $socket = bless { reads => \@reads, sent => [] }, 'Local::ReceiveSocket';
	my $kore = bless {client => $socket, incomingPackets => '', serverPackets => '', clientPackets => ''}, 'Local::ReceiveKore';
	return ($kore, $socket);
}
sub simulate_parser {
	my ($kore, $copy) = @_;
	$kore->clientSend($copy) if defined($copy) && $kore->shouldForwardParsedServerData;
}

local *Network::XKore::dataWaiting;
local *Network::XKore::timeOut;
*Network::XKore::dataWaiting = sub { 1 };
*Network::XKore::timeOut = sub { 0 };
$Globals::messageSender = {packet_lut => {map_login => '0436'}, encryption => {}};
$Globals::masterServer = {serverType => 'ZeroAmericas'};
$Globals::conState = Network::NOT_CONNECTED();

my $r1 = pack('v C2', 0x02AE, 3, 4);
my $r2 = pack('v C2', 0x0BC7, 5, 6);
my $s = pack('v C2', 0x0436, 7, 8);
my ($coalesced, $socket) = new_kore(frame('R', $r1) . frame('S', $s) . frame('R', $r2));
my $copy = $coalesced->serverRecv;
is($copy, $r1 . $r2, 'coalesced pre-map and map chunks reach parser in order');
simulate_parser($coalesced, $copy);
is_deeply($socket->{sent}, [frame('R', $r1), frame('S', $s), frame('R', $r2)], 'coalesced frames are forwarded once in order including 02AE');

$Globals::masterServer = {serverType => 'ROza'};
$Globals::conState = Network::NOT_CONNECTED();
my ($canonical, $canonical_socket) = new_kore(frame('R', $r1) . frame('S', $s) . frame('R', $r2));
my $canonical_copy = $canonical->serverRecv;
is($canonical_copy, $r1 . $r2, 'ROza coalesced frames reach parser in order');
simulate_parser($canonical, $canonical_copy);
is_deeply($canonical_socket->{sent}, [frame('R', $r1), frame('S', $s), frame('R', $r2)], 'ROza frames are forwarded exactly once');
$Globals::masterServer = {serverType => 'ZeroAmericas'};
$Globals::conState = Network::NOT_CONNECTED();

my $frame = frame('R', $r1);
my ($split, $split_socket) = new_kore(substr($frame, 0, 2), substr($frame, 2, 2), substr($frame, 4));
is($split->serverRecv, undef, 'partial header is held');
is($split->serverRecv, undef, 'partial payload is held');
my $split_copy = $split->serverRecv;
is($split_copy, $r1, 'fragmented frame reaches parser intact');
simulate_parser($split, $split_copy);
is_deeply($split_socket->{sent}, [$frame], 'fragmented frame reaches client exactly once');

$Globals::masterServer = {serverType => 'Zero'};
my ($other, $other_socket) = new_kore(frame('R', $r2));
my $other_copy = $other->serverRecv;
is_deeply($other_socket->{sent}, [], 'other server waits for parsed result');
simulate_parser($other, $other_copy);
is_deeply($other_socket->{sent}, [frame('R', $r2)], 'other server retains normal parser forwarding');

$Globals::conState = Network::IN_GAME_BUT_UNINITIALIZED();
my ($initializing, $initializing_socket) = new_kore(frame('R', $r2));
$initializing->{uninitializedCharacter} = 1;
my $initializing_copy = $initializing->serverRecv;
simulate_parser($initializing, $initializing_copy);
is_deeply($initializing_socket->{sent}, [frame('R', $r2)], 'other server forwards initialization data exactly once');

done_testing();
