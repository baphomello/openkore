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

{
	package Local::XKore;
	use base 'Network::XKore';
	sub serverAlive { !$_[0]->{dead} }
	sub getState { Network::IN_GAME() }
}
{
	package Local::Socket;
	sub send { push @{$_[0]->{sent}}, $_[1] }
}
{
	package Local::OtherNetwork;
	sub serverAlive { 1 }
	sub serverSend { push @{$_[0]->{sent}}, $_[1] }
	sub getState { Network::IN_GAME() }
}

$Globals::masterServer = { serverType => 'ZeroAmericas' };
my $socket = bless {sent => []}, 'Local::Socket';
my $network = bless {client => $socket}, 'Local::XKore';
my $sender = bless {
	net => $network,
	packet_lut => {map_login => '0072'},
	encryption => {crypt_key => 17, crypt_key_1 => 17, crypt_key_2 => 3, crypt_key_3 => 5},
}, 'Network::Send';
my $message = pack('v C3', 0x0085, 1, 2, 3);

$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 17, 'blocked send does not advance encryption state');
is(scalar @{$socket->{sent}}, 0, 'blocked send does not reach network');

$network->{zeroAmericasTransparent} = 1;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 88, 'already permitted send advances encryption as before');
is(scalar @{$socket->{sent}}, 1, 'already permitted send reaches network');

delete $network->{zeroAmericasTransparent};
$Globals::masterServer = { serverType => 'Zero' };
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 443, 'other XKore profiles keep their existing send behavior');
is(scalar @{$socket->{sent}}, 2, 'other XKore profiles continue to send');

my $other = bless {sent => []}, 'Local::OtherNetwork';
$sender->{net} = $other;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 2218, 'transports without the optional guard still advance encryption');
is(scalar @{$other->{sent}}, 1, 'transports without the optional guard still send');

$sender->{net} = $network;
$Globals::masterServer = undef;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 11093, 'unset server profile preserves existing XKore send behavior');
is(scalar @{$socket->{sent}}, 3, 'unset server profile does not reject a send');

$network->{dead} = 1;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 11093, 'disconnected transport does not advance encryption');
is(scalar @{$socket->{sent}}, 3, 'disconnected transport does not send');

done_testing();
