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
my $real_client_data = \&Network::XKore::onClientData;
my $real_server_send = \&Network::XKore::serverSend;

{
	package Local::OrderSocket;
	sub recv {
		my ($self) = @_;
		my $value = shift @{$self->{reads}};
		die "socket error\n" if defined($value) && $value eq 'socket-error';
		$_[1] = $value;
		return defined($value) ? length($value) : 0;
	}
	sub send {
		my ($self, $message) = @_;
		die "write error\n" if $self->{write_error};
		push @{$self->{written}}, $message;
		return length($message);
	}
}
{
	package Local::OrderSender;
	sub process {
		my ($self, $tokenizer) = @_;
		my @messages;
		my $type;
		while (my $message = $tokenizer->readNext(\$type)) { push @messages, $message }
		return @messages;
	}
	sub sendToServer { $_[0]{net}->serverSend($_[1]) }
}

sub frame { $_[0] . pack('v', length($_[1])) . $_[1] }
sub network {
	my (@reads) = @_;
	return bless {
		client => bless({reads => \@reads}, 'Local::OrderSocket'),
		incomingPackets => '', serverPackets => '', clientPackets => '', events => [],
	}, 'Network::XKore';
}

local *Network::XKore::dataWaiting = sub { scalar @{${$_[0]}->{reads}} };
my $timed_out = 0;
local *Network::XKore::timeOut = sub { $timed_out };
local *Network::XKore::injectSync = sub { $_[0]{sync_count}++ };
my $state = Network::IN_GAME();
local *Network::XKore::getState = sub { $state };
local *Network::XKore::serverSend = sub { push @{$_[0]{forwarded}}, ['S', $_[1]] };
local *Network::XKore::clientSend = sub { push @{$_[0]{forwarded}}, ['R', $_[1]] };
local *Network::XKore::onClientData = sub {
	my ($self, $msg) = @_;
	push @{$self->{events}}, [$msg, $self->{serverPackets}];
	die "callback error\n" if $self->{callback_throws};
	delete $self->{client} if $self->{callback_closes};
	return $self->{callback_result};
};
$Globals::conState = Network::IN_GAME();
$Globals::masterServer = {serverType => 'Zero'};
$Globals::messageSender = {encryption => {}};

for my $value (undef, 0, 1) {
	my $name = defined($value) ? $value : 'undef';
	my $net = network(frame('S', 'first') . frame('R', 'reply') . frame('S', 'last'));
	$net->{callback_result} = $value;
	ok(!defined($net->recv), "first callback keeps existing return when it returns $name");
	is_deeply($net->{events}, [['first', '']], "first callback runs once when it returns $name");
	ok(!defined($net->recv), "second callback keeps existing return when it returns $name");
	is_deeply($net->{events}, [['first', ''], ['last', 'reply']], "S/R/S order when callback returns $name");
	is($net->{incomingPackets}, '', "no stranded frame when callback returns $name");
}

my $partial = frame('S', 'fragmented');
my $net = network(substr($partial, 0, 1), substr($partial, 1, 2), substr($partial, 3, 4), substr($partial, 7));
for (1..3) { $net->recv; is(scalar @{$net->{events}}, 0, "fragment $_ waits for completion") }
$net->recv;
is_deeply($net->{events}, [['fragmented', '']], 'fragmented frame processed once');
is($net->{incomingPackets}, '', 'fragmented frame drained');

my $buffered = network();
$buffered->{incomingPackets} = frame('R', 'queued');
is($buffered->recv, 1, 'complete buffered frame processed without new data');
is($buffered->{serverPackets}, 'queued', 'buffered frame reaches receiver');
is($buffered->{incomingPackets}, '', 'buffered frame removed');
my $incomplete = network();
$incomplete->{incomingPackets} = substr(frame('R', 'queued'), 0, 4);
ok(!defined $incomplete->recv, 'incomplete buffered frame waits without new data');
is($incomplete->{incomingPackets}, substr(frame('R', 'queued'), 0, 4), 'incomplete buffer retained');

$state = Network::CONNECTED_TO_CHAR_SERVER();
my $character = network(frame('S', 'character') . frame('R', 'response'));
$character->recv;
is_deeply($character->{events}, [['character', '']], 'character-server client frame processed');
$character->recv;
is($character->{serverPackets}, 'response', 'character-server response follows client frame');
$state = Network::NOT_CONNECTED();
my $before_login = network(frame('S', 'login') . frame('R', 'response'));
$before_login->recv;
is($before_login->{clientPackets}, 'login', 'pre-login client frame remains queued');
is($before_login->{serverPackets}, 'response', 'pre-login server frame remains queued');
$state = Network::IN_GAME_BUT_UNINITIALIZED();
my $uninitialized = network(frame('R', 'server') . frame('S', 'client'));
$uninitialized->{uninitializedCharacter} = 1;
$uninitialized->recv;
is_deeply($uninitialized->{forwarded}, [['R', 'server'], ['S', 'client']], 'uninitialized relay keeps frame order');
$state = Network::IN_GAME();

for my $read ('', undef, 'socket-error') {
	my $name = !defined($read) ? 'undef' : length($read) ? 'socket error' : 'EOF';
	my $broken = network($read);
	ok(!defined $broken->recv, "$name returns undef");
	ok(!exists $broken->{client}, "$name clears client");
	ok(!defined $broken->recv, "$name leaves no active client");
}

my $error = network(frame('S', 'error') . frame('R', 'after'));
$error->{callback_throws} = 1;
my $ok = eval { $error->recv; 1 };
ok(!$ok && $@ =~ /callback error/, 'callback exception propagates');
is($error->{serverPackets}, '', 'following frame is not processed after callback exception');
is($error->{incomingPackets}, frame('R', 'after'), 'following frame remains buffered after callback exception');
$error->{callback_throws} = 0;
is($error->recv, 1, 'buffered frame resumes after callback exception without new data');
is($error->{serverPackets}, 'after', 'buffered frame delivered after callback exception');

my $closed = network(frame('S', 'close') . frame('R', 'after'));
$closed->{callback_closes} = 1;
ok(!defined $closed->recv, 'callback closing client stops receive');
is($closed->{incomingPackets}, frame('R', 'after'), 'callback closing client preserves unprocessed bytes');

$timed_out = 1;
my $sync = network(frame('R', 'active'));
$sync->recv;
is($sync->{sync_count}, 1, 'keepalive remains scheduled after server frame');
$timed_out = 0;
my $large_payload = 'x' x 32760;
my $large = network(frame('R', $large_payload) . frame('R', 'last'));
$large->recv;
is(length($large->{serverPackets}), length($large_payload) + 4, 'large buffer and following frame are complete');
is(substr($large->{serverPackets}, -4), 'last', 'large buffer preserves next frame');
is($large->{incomingPackets}, '', 'large buffer is drained');

{
	my @trace;
	local *Network::XKore::onClientData = sub { push @trace, 'client callback' };
	my $public = network(frame('R', 'first') . frame('S', 'client') . frame('R', 'last'));
	my $first = $public->serverRecv;
	push @trace, "server parser: $first" if defined $first;
	ok(!defined($public->clientRecv), 'clientRecv drains following R without returning client bytes');
	my $last = $public->serverRecv;
	push @trace, "server parser: $last" if defined $last;
	is_deeply(\@trace, ['client callback', 'server parser: first', 'server parser: last'], 'serverRecv/clientRecv delivers buffered R frames on subsequent turns');
	is($public->{incomingPackets}, '', 'public receive methods drain R/S/R input');
}
{
	my @trace;
	local *Network::XKore::onClientData = sub { push @trace, 'client callback' };
	my $public = network(frame('R', 'first') . frame('S', 'client') . frame('R', 'last'));
	ok(!defined($public->clientRecv), 'clientRecv first does not return in-game client bytes');
	my $server = $public->serverRecv;
	push @trace, "server parser: $server" if defined $server;
	is_deeply(\@trace, ['client callback', 'server parser: firstlast'], 'clientRecv/serverRecv delivers both R frames after callback');
	is($public->{incomingPackets}, '', 'reversed public receive calls drain R/S/R input');
}

{
	local *Network::XKore::onClientData = $real_client_data;
	local *Network::XKore::serverSend = $real_server_send;
	local *Network::XKore::serverAlive = sub { 1 };
	my $first = pack('v', 0x0085);
	my $second = pack('v', 0x0086);
	my %lengths = ('0085' => {length => 2}, '0086' => {length => 2});
	my $real = network(frame('S', $first . $second) . frame('R', 'reply'));
	$real->{tokenizer} = Network::MessageTokenizer->new(\%lengths);
	$Globals::messageSender = bless {net => $real, encryption => {}}, 'Local::OrderSender';
	$real->recv;
	is_deeply($real->{client}{written}, [frame('S', $first), frame('S', $second)], 'real callback recursively sends coalesced client packets in order');
	$real->recv;
	is($real->{serverPackets}, 'reply', 'server frame processed after recursive client callback');
	is($real->{incomingPackets}, '', 'recursive client callback leaves no stranded frame');

	my $failure = network(frame('S', $first . $second) . frame('R', 'after'));
	$failure->{tokenizer} = Network::MessageTokenizer->new(\%lengths);
	$failure->{client}{write_error} = 1;
	$Globals::messageSender = bless {net => $failure, encryption => {}}, 'Local::OrderSender';
	my $ok = eval { $failure->recv; 1 };
	ok(!$ok && $@ =~ /write error/, 'write error from real callback propagates');
	is($failure->{serverPackets}, '', 'server frame not processed after write error');
	is($failure->{incomingPackets}, frame('R', 'after'), 'server frame retained after write error');
}

done_testing();
