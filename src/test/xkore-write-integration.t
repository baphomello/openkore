use strict;
use warnings;
no warnings 'once';
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Errno qw(EAGAIN ECONNRESET);
use IO::Socket::INET;
use Network::XKore;
use Network;
use Globals;

{
	package Local::Socket;
	sub new { bless {plan => $_[1] || [], wire => '', alive => 1}, $_[0] }
	sub connected { $_[0]{alive} }
	sub blocking { return undef if $_[0]{fail_blocking}; return 1 }
	sub close { $_[0]{alive} = 0; 1 }
	sub send {
		my ($self, $msg) = @_;
		if (my $callback = delete $self->{callback}) { $callback->() }
		my $step = @{$self->{plan}} ? shift @{$self->{plan}} : length($msg);
		if ($step eq 'again') { $! = Errno::EAGAIN(); return undef }
		$step = length($msg) if $step > length($msg);
		$self->{wire} .= substr($msg, 0, $step);
		return $step;
	}
	sub recv {
		my ($self) = @_;
		my $next = shift @{$self->{reads}};
		if ($next eq 'again') { $! = Errno::EAGAIN(); return undef }
		if ($next eq 'fatal') { $! = Errno::ECONNRESET(); return undef }
		$_[1] = $next;
		return '';
	}
}
{
	package Local::Listener;
	sub accept { $_[0]{next} }
}
{
	package Local::Kore;
	use base 'Network::XKore';
	sub DESTROY { }
	sub resetPacketState { }
}

sub frame { return $_[0] . pack('v', length($_[1])) . $_[1] }
sub net {
	my ($socket) = @_;
	return bless {client => $socket, incomingPackets => '', serverPackets => '', clientPackets => ''}, 'Local::Kore';
}
$Globals::masterServer = {serverType => 'Zero'};
$Globals::conState = Network::NOT_CONNECTED();
local *Network::XKore::dataWaiting;
local *Network::XKore::timeOut;
*Network::XKore::dataWaiting = sub { 1 };
*Network::XKore::timeOut = sub { 0 };
my $socket = Local::Socket->new([2, 'again', 999]);
my $kore = net($socket);
my $a = pack('v', 0x0100);
$kore->serverSend($a);
$kore->sendRawToServer('b');
$kore->clientSend('cd');
$kore->sendRawToClient('ef');
$kore->injectSync;
for (1..8) { $kore->checkConnection }
is($socket->{wire}, frame('S',$a) . frame('S','b') . frame('R','cd') . frame('R','ef') . frame('K',''), 'all five paths preserve complete frames and FIFO after partial write');

$socket = Local::Socket->new([]);
$kore = net($socket);
$socket->{callback} = sub { $kore->sendRawToServer('second') };
$kore->sendRawToClient('first');
for (1..4) { $kore->checkConnection }
is($socket->{wire}, frame('R','first') . frame('S','second'), 'reentrant send preserves order without duplicates');

$socket = Local::Socket->new([]);
$socket->{reads} = ['again', ''];
$kore = net($socket);
is($kore->serverRecv, undef, 'transient recv has no packet');
ok(exists $kore->{client}, 'EAGAIN recv retains connection');
is($kore->serverRecv, undef, 'EOF has no packet');
ok(!exists $kore->{client}, 'EOF removes connection');

$socket = Local::Socket->new([1, 'again']);
$kore = net($socket);
$kore->sendRawToClient('old');
my $fresh = Local::Socket->new([]);
$kore->{server} = bless {next => $fresh}, 'Local::Listener';
$kore->waitForClient;
$kore->sendRawToClient('new');
for (1..4) { $kore->checkConnection }
is($fresh->{wire}, frame('R','new'), 'reconnect excludes remaining bytes from old socket');

$socket = Local::Socket->new([0]);
$socket->{reads} = [frame('R','xy')];
$kore = net($socket);
$Globals::masterServer = {serverType => 'ROza'};
is($kore->serverRecv, undef, 'failed client forwarding does not expose an unforwarded parser copy');
ok(!exists $kore->{client}, 'zero-byte write closes the connection');

$socket = Local::Socket->new([]);
$socket->{reads} = ['fatal'];
$kore = net($socket);
is($kore->serverRecv, undef, 'fatal recv returns no data');
ok(!exists $kore->{client}, 'fatal recv closes the connection');

$socket = Local::Socket->new([]);
$kore = net($socket);
ok(!$kore->sendRawToClient('x' x 65536), 'oversized outer frame is rejected');
is(length($socket->{wire}), 0, 'oversized outer frame writes no truncated header');
ok(!exists $kore->{client} && !$socket->{alive}, 'oversized frame closes the connection');
ok(!$kore->sendRawToClient('after'), 'oversized frame prevents later writes on old stream');
is(length($socket->{wire}), 0, 'no later frame can reach the damaged stream');

$socket = Local::Socket->new([('again') x 100]);
$kore = net($socket);
my $frame = 'x' x 65000;
for (1..100) { last unless $kore->sendRawToClient($frame) }
ok(!exists $kore->{client}, 'queue overflow closes the connection instead of silently dropping a frame');

$kore = net(undef);
$kore->{server} = bless {next => undef}, 'Local::Listener';
my $result = eval { $kore->waitForClient };
my $exception = $@;
ok(!defined $result, 'failed accept returns failure');
is($exception, '', 'failed accept does not dereference an absent socket');

$fresh = Local::Socket->new([]);
$fresh->{fail_blocking} = 1;
$kore = net(undef);
$kore->{server} = bless {next => $fresh}, 'Local::Listener';
$result = eval { $kore->waitForClient };
$exception = $@;
ok(!defined $result, 'nonblocking setup failure returns failure');
is($exception, '', 'nonblocking setup failure does not throw');
ok(!exists $kore->{client} && !$fresh->{alive}, 'nonblocking setup failure closes accepted socket');

for my $profile ('Zero', 'ROla') {
	for my $end ('', 'fatal') {
		$Globals::masterServer = {serverType => $profile};
		$Globals::conState = Network::NOT_CONNECTED();
		$socket = Local::Socket->new([]);
		$socket->{reads} = [frame('S','abc'), $end];
		$kore = net($socket);
		$kore->serverRecv;
		$kore->serverRecv;
		is($kore->clientRecv, 'abc', "$profile retains client-bound buffered bytes after " . ($end || 'EOF'));

		$socket = Local::Socket->new([]);
		$socket->{reads} = [frame('R','def'), $end];
		$kore = net($socket);
		$kore->clientRecv;
		$kore->clientRecv;
		is($kore->serverRecv, 'def', "$profile retains server-bound buffered bytes after " . ($end || 'EOF'));
	}
}

$Globals::masterServer = {serverType => 'ROza'};
$socket = Local::Socket->new([]);
$socket->{reads} = [frame('R','xyz'), ''];
$kore = net($socket);
$kore->clientRecv;
$kore->clientRecv;
is($kore->serverRecv, 'xyz', 'ROza retains already forwarded server data after EOF');

$socket = Local::Socket->new([]);
$socket->{reads} = [frame('V','unknown'), frame('V','M1'), ''];
$kore = net($socket);
$kore->serverRecv;
ok(!$kore->sendNativeMove(128, 246), 'unknown bridge capabilities do not enable movement');
$kore->serverRecv;
ok($kore->sendNativeMove(128, 246), 'advertised movement capability enables the native request');
is($socket->{wire}, frame('M', pack('v2', 128, 246)), 'movement uses a dedicated frame');
$kore->serverRecv;
ok(!$kore->{nativeMoveReady}, 'disconnect clears the movement capability');

$Globals::masterServer = {serverType => 'Zero'};
$socket = Local::Socket->new([]);
$socket->{reads} = [frame('S','old-input')];
$kore = net($socket);
$kore->serverRecv;
$fresh = Local::Socket->new([]);
$fresh->{reads} = ['again'];
$kore->{server} = bless {next => $fresh}, 'Local::Listener';
$kore->waitForClient;
is($kore->clientRecv, undef, 'new session discards old buffered incoming data');

SKIP: {
	my $listener = IO::Socket::INET->new(Listen => 2, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp');
	skip 'loopback listener unavailable', 5 unless $listener;
	my $peer = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $listener->sockport, Proto => 'tcp');
	skip 'loopback connection unavailable', 5 unless $peer;
	$peer->blocking(0);
	$kore = net(undef);
	$kore->{server} = $listener;
	ok($kore->waitForClient, 'real loopback accepted in nonblocking mode');
	$kore->sendRawToClient('client');
	$kore->sendRawToServer('server');
	$kore->injectSync;
	my $expected = frame('R','client') . frame('S','server') . frame('K','');
	my $got = '';
	for (1..100) {
		$kore->checkConnection;
		my $part = '';
		$peer->recv($part, 1024);
		$got .= $part;
		last if length($got) == length($expected);
		select undef, undef, undef, 0.01;
	}
	is($got, $expected, 'real loopback receives ordered outer frames');
	my $peer2 = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $listener->sockport, Proto => 'tcp');
	if ($peer2) {
		$peer2->blocking(0);
		ok($kore->waitForClient, 'real second connection replaces first');
		$kore->sendRawToClient('fresh');
		my $next = '';
		for (1..100) { my $part = ''; $peer2->recv($part, 1024); $next .= $part; last if length($next) >= 8; select undef, undef, undef, 0.01 }
		is($next, frame('R','fresh'), 'new loopback receives only its own frame');
		$kore->_discardClient;
		ok(!$kore->clientAlive, 'discard closes real client socket');
		close $peer2;
	} else {
		fail('real second connection replaces first');
		fail('new loopback receives only its own frame');
		fail('discard closes real client socket');
	}
	close $peer;
	close $listener;
}

done_testing;
