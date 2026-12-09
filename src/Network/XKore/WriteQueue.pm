package Network::XKore::WriteQueue;

use strict;
use warnings;
use bytes;
use Errno qw(EAGAIN EWOULDBLOCK EINTR);

sub new {
	my ($class, $socket, $limit) = @_;
	die 'socket and positive limit required' unless $socket && $limit && $limit > 0;
	return bless { socket => $socket, limit => $limit, bytes => '', failed => 0 }, $class;
}

sub enqueue {
	my ($self, $data) = @_;
	return 0 if $self->{failed} || !defined $data;
	return 0 if length($self->{bytes}) + length($data) > $self->{limit};
	$self->{bytes} .= $data;
	return 1;
}

sub pending { return length($_[0]->{bytes}) }

sub flush {
	my ($self) = @_;
	return 0 if $self->{failed};
	return 1 unless length($self->{bytes});
	return 1 if $self->{flushing};
	local $self->{flushing} = 1;
	my $data = $self->{bytes};
	my ($sent, $exception, $err);
	if ($^O eq 'MSWin32') {
		$sent = eval { $self->{socket}->send($data) };
		$err = 0 + $!;
		$exception = $@;
	} else {
		local $SIG{PIPE} = 'IGNORE';
		$sent = eval { $self->{socket}->send($data) };
		$err = 0 + $!;
		$exception = $@;
	}
	if ($exception) {
		$self->{failed} = 1;
		$self->{bytes} = '';
		return 0;
	}
	if (!defined $sent) {
		return 1 if $err == EAGAIN || $err == EWOULDBLOCK || $err == EINTR;
		$self->{failed} = 1;
		$self->{bytes} = '';
		return 0;
	}
	if ($sent <= 0 || $sent > length($data)) {
		$self->{failed} = 1;
		$self->{bytes} = '';
		return 0;
	}
	substr($self->{bytes}, 0, $sent, '');
	return 1;
}

1;
