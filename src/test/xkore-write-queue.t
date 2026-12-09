use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..";
use Test::More;
use Errno qw(EAGAIN EWOULDBLOCK EINTR ECONNRESET);
use IO::Socket::INET;
use Socket qw(SOL_SOCKET SO_SNDBUF SO_RCVBUF AF_UNIX SOCK_STREAM PF_UNSPEC);
use Time::HiRes qw(time);
use Network::XKore::WriteQueue;

{
	package Local::ShortSocket;
	sub new { bless { plan => $_[1], wire => '' }, $_[0] }
	sub send {
		my ($self, $data) = @_;
		my $next = shift @{$self->{plan}};
		if (!defined $next) { $! = Errno::EAGAIN(); return undef }
		if ($next eq 'interrupt') { $! = Errno::EINTR(); return undef }
		if ($next eq 'fatal') { $! = Errno::ECONNRESET(); return undef }
		my $n = $next < length($data) ? $next : length($data);
		$self->{wire} .= substr($data, 0, $n);
		return $n;
	}
}
{
	package Local::TrackedSocket;
	use base 'IO::Socket';
	our $tracker;
	sub send { my $self = shift; syswrite($tracker, 'S'); return $self->SUPER::send(@_) }
}

my $mock = Local::ShortSocket->new([2, undef, 'interrupt', 2, 20]);
my $queue = Network::XKore::WriteQueue->new($mock, 32);
ok($queue->enqueue('ABC'), 'enqueue first frame');
ok($queue->enqueue('def'), 'enqueue next frame');
ok($queue->flush, 'partial write retained');
is($mock->{wire}, 'AB', 'only accepted prefix was written');
ok($queue->flush, 'EAGAIN leaves connection usable');
ok($queue->flush, 'EINTR leaves connection usable');
ok($queue->flush, 'second partial write retained');
ok($queue->flush, 'remaining data flushed');
is($mock->{wire}, 'ABCdef', 'interleaved frames preserve order');
is($queue->pending, 0, 'queue drained');

my $bad = Local::ShortSocket->new([0]);
my $failed = Network::XKore::WriteQueue->new($bad, 4);
ok($failed->enqueue('old'), 'enqueue old connection data');
ok(!$failed->flush, 'zero-byte send is an error');
ok(!$failed->enqueue('x'), 'failed queue rejects new writes');
my $new = Local::ShortSocket->new([20]);
my $replacement = Network::XKore::WriteQueue->new($new, 4);
ok($replacement->enqueue('new'), 'replacement has fresh state');
ok($replacement->flush, 'replacement drains');
is($new->{wire}, 'new', 'replacement excludes prior connection data');
ok(!$replacement->enqueue('12345'), 'bounded queue rejects overflow');
my $fatal = Network::XKore::WriteQueue->new(Local::ShortSocket->new(['fatal']), 16);
ok($fatal->enqueue('payload'), 'enqueue before fatal failure');
ok(!$fatal->flush, 'fatal socket error is surfaced');
is($fatal->pending, 0, 'fatal socket error discards old data');

SKIP: {
	skip 'Unix socketpair unavailable', 3 if $^O eq 'MSWin32';
	socketpair(my $left, my $right, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or skip 'socketpair unavailable', 3;
	pipe(my $track_in, my $track_out) or skip 'pipe unavailable', 3;
	close $right;
	my $pid = fork;
	skip 'fork unavailable', 3 unless defined $pid;
	if (!$pid) {
		close $track_in;
		$SIG{PIPE} = 'DEFAULT';
		bless $left, 'Local::TrackedSocket';
		$Local::TrackedSocket::tracker = $track_out;
		my $closed = Network::XKore::WriteQueue->new($left, 64);
		$closed->enqueue('write-to-closed-peer');
		exit($closed->flush ? 1 : 0);
	}
	close $track_out;
	waitpid($pid, 0);
	my $status = $?;
	my $marker = '';
	sysread($track_in, $marker, 1);
	is($marker, 'S', 'real socket send was invoked');
	is($status & 127, 0, 'closed peer does not terminate the process with SIGPIPE');
	is($status >> 8, 0, 'closed peer is reported as a write failure');
	close $track_in;
	close $left;
}

SKIP: {
	skip 'SIGPIPE not available on Windows', 1 if $^O eq 'MSWin32';
	my $handler = sub { };
	local $SIG{PIPE} = $handler;
	my $q = Network::XKore::WriteQueue->new(Local::ShortSocket->new([10]), 64);
	$q->enqueue('safe');
	$q->flush;
	is($SIG{PIPE}, $handler, 'flush restores the previous SIGPIPE handler');
}

SKIP: {
	my $listener = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp');
	skip 'loopback TCP unavailable', 4 unless $listener;
	my $sender = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $listener->sockport, Proto => 'tcp');
	my $reader = $sender && $listener->accept;
	skip 'loopback TCP connection unavailable', 4 unless $reader;
	$sender->blocking(0);
	$reader->blocking(0);
	my $real = Network::XKore::WriteQueue->new($sender, 1024);
	ok($real->enqueue('loop') && $real->enqueue('back'), 'loopback enqueues multiple frames');
	ok($real->flush, 'loopback write succeeds');
	my $got = '';
	for (1..100) {
		my $part = '';
		$reader->recv($part, 1024);
		$got .= $part;
		last if length($got) >= 8;
		select undef, undef, undef, 0.01;
	}
	is($got, 'loopback', 'loopback receives exact ordered bytes');
	is($real->pending, 0, 'loopback queue drained');
	close $reader;
	close $sender;
	close $listener;
}

SKIP: {
	my $listener = IO::Socket::INET->new(Listen => 2, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp');
	skip 'loopback TCP unavailable', 8 unless $listener;
	my $sender = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $listener->sockport, Proto => 'tcp');
	my $reader = $sender && $listener->accept;
	skip 'loopback TCP connection unavailable', 8 unless $reader;
	$sender->blocking(0);
	$reader->blocking(0);
	setsockopt($sender, SOL_SOCKET, SO_SNDBUF, pack('i', 4096));
	setsockopt($reader, SOL_SOCKET, SO_RCVBUF, pack('i', 4096));
	my $chunk = ('abcde0123456789' x 4000);
	my $payload = '';
	my $real = Network::XKore::WriteQueue->new($sender, 4 * 1024 * 1024);
	my $blocked = 0;
	my $send_failed = 0;
	my $send_errno = 0;
	my $pressure_deadline = time + 10;
	for (1..20) {
		last if time >= $pressure_deadline;
		unless ($real->enqueue($chunk)) { $send_failed = 1; last }
		$payload .= $chunk;
		my $before = $real->pending;
		my $ok = $real->flush;
		$send_errno = 0 + $!;
		if (!$ok) { $send_failed = 1; last }
		if ($real->pending == $before && ($send_errno == EAGAIN || $send_errno == EWOULDBLOCK)) { $blocked = 1; last }
	}
	ok(length($payload) && !$send_failed, 'enqueue data for loopback backpressure');
	SKIP: {
		skip 'loopback did not produce EAGAIN within the budget', 1 if !$blocked && !$send_failed;
		ok($blocked, "real nonblocking loopback produced EAGAIN without a reader (failed=$send_failed errno=$send_errno)");
	}
	setsockopt($reader, SOL_SOCKET, SO_RCVBUF, pack('i', 1048576));
	my $got = '';
	my $drain_deadline = time + 15;
	while (time < $drain_deadline) {
		if ($real->pending && !$real->flush) { $send_failed = 1; last }
		my $part = '';
		$reader->recv($part, 65536);
		$got .= $part;
		last if length($got) == length($payload) && !$real->pending;
		select undef, undef, undef, 0.001;
	}
	is($real->pending, 0, 'loopback drains after backpressure');
	ok($got eq $payload, 'loopback preserves the full byte stream');
	my $old = Network::XKore::WriteQueue->new($sender, 64);
	ok($old->enqueue('old-connection'), 'queue contains unsent old data');
	close $sender;
	close $reader;
	my $sender2 = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $listener->sockport, Proto => 'tcp');
	my $reader2 = $sender2 && $listener->accept;
	if ($sender2 && $reader2) {
		$sender2->blocking(0);
		$reader2->blocking(0);
		my $fresh = Network::XKore::WriteQueue->new($sender2, 64);
		ok($fresh->enqueue('new-connection') && $fresh->flush, 'new socket has a fresh queue');
		my $new = '';
		for (1..100) { my $part = ''; $reader2->recv($part, 64); $new .= $part; last if length($new) >= 14; select undef, undef, undef, 0.01 }
		is($new, 'new-connection', 'reconnect does not transmit old queued bytes');
		is($old->pending, length('old-connection'), 'old bytes remain isolated in the unused object');
		close $reader2;
		close $sender2;
	} else {
		fail('new socket has a fresh queue');
		fail('reconnect does not transmit old queued bytes');
		fail('old bytes remain isolated in the unused object');
	}
	close $listener;
}

done_testing;
