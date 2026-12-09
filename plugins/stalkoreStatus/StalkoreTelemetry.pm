package StalkoreTelemetry;

use strict;
use warnings;
use File::Spec ();
use File::Spec::Win32 ();
use JSON::Tiny qw(decode_json);
use Time::HiRes ();

use constant MAX_BYTES => 65536;
use constant MAX_SESSIONS => 64;
use constant MAX_SAFE => '9007199254740991';
use constant MAX_U64 => '18446744073709551615';
use constant MAX_TICK => 4294967295;
use constant TICK_MODULUS => 4294967296;
use constant MAX_TICK_AGE => 5000;

my $tick_api;

sub _windows_drive_type {
	my ($directory) = @_;
	return unless $directory =~ /\A([A-Za-z]):[\\\/]/;
	my $drive = $1;
	my $api = eval { require Win32::API; Win32::API->new('kernel32', 'GetDriveTypeW', 'P', 'N') };
	return unless $api;
	my $root = "${drive}:\\";
	my $wide = pack('v*', (map { ord } split //, $root), 0);
	my $type = eval { $api->Call($wide) };
	return $@ ? undef : $type;
}

sub _directory_supported {
	my ($directory, $platform, $probe) = @_;
	return unless defined($directory) && !ref($directory) && length($directory) && $directory !~ /\0|\A(?:\\\\|\/\/)/;
	if ($platform eq 'MSWin32') {
		return unless $directory =~ /\A[A-Za-z]:[\\\/]/ && File::Spec::Win32->file_name_is_absolute($directory);
		my $type = eval { $probe->($directory) };
		return if $@ || !defined($type);
		return $type == 2 || $type == 3 || $type == 6;
	}
	return File::Spec->file_name_is_absolute($directory);
}

sub new {
	my ($class, %args) = @_;
	my $directory = $args{directory};
	return unless _directory_supported($directory, $^O, \&_windows_drive_type);
	return bless {
		path => File::Spec->catfile($directory, 'redirect.json'),
		ttl => defined($args{ttl}) ? $args{ttl} : 5,
	}, $class;
}

sub monotonic {
	my $now = eval { Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) };
	return $@ ? undef : $now;
}

sub windows_tick {
	return unless $^O eq 'MSWin32';
	$tick_api ||= eval { require Win32::API; Win32::API->new('kernel32', 'GetTickCount', '', 'N') };
	return unless $tick_api;
	my $tick = eval { $tick_api->Call() };
	return if $@ || !defined($tick) || ref($tick);
	return unless "$tick" =~ /\A-?[0-9]+\z/;
	$tick += TICK_MODULUS if $tick < 0;
	return unless $tick >= 0 && $tick <= MAX_TICK;
	return $tick;
}

sub unknown {
	return { state => 'unknown', mode => 'unknown', modal => 'unknown', disconnected => 'unknown', connection => 'unconfirmed' };
}

sub invalidate {
	my ($self) = @_;
	delete @{$self}{qw(identity relay_seq relay_at relay_seen client_seq client_at client_seen client_value last_now)};
	return unknown();
}

sub _keys_are {
	my ($value, @keys) = @_;
	return unless ref($value) eq 'HASH' && keys(%$value) == @keys;
	for my $key (@keys) { return unless exists $value->{$key} }
	return 1;
}

sub _decimal {
	my ($value, $limit, $positive) = @_;
	return if !defined($value) || ref($value);
	my $text = "$value";
	return unless $text =~ /\A(?:0|[1-9][0-9]*)\z/;
	return if $positive && $text eq '0';
	return if length($text) > length($limit) || (length($text) == length($limit) && $text gt $limit);
	return $text;
}

sub _uint {
	my ($value, $positive) = @_;
	return _decimal($value, MAX_SAFE, $positive);
}

sub _identity {
	my ($value, $with_epoch) = @_;
	my @keys = qw(pid started seq observed_tick);
	push @keys, 'epoch' if $with_epoch;
	return unless _keys_are($value, @keys);
	my $pid = _uint($value->{pid}, 1);
	my $started = _decimal($value->{started}, MAX_U64, 1);
	my $seq = _uint($value->{seq}, 0);
	my $tick = _uint($value->{observed_tick}, 0);
	return unless defined($pid) && $pid <= 4294967295 && defined($started) && defined($seq) && defined($tick) && $tick <= MAX_TICK;
	my $epoch = $with_epoch ? _uint($value->{epoch}, 1) : undef;
	return if $with_epoch && !defined($epoch);
	return { pid => $pid, started => $started, seq => $seq, epoch => $epoch, observed_tick => $tick };
}

sub _decode {
	my ($raw) = @_;
	return unless defined($raw) && !ref($raw) && length($raw) && length($raw) <= MAX_BYTES;
	my $structure = $raw;
	$structure =~ s/"(?:[^"\\]|\\.)*"/""/gs;
	return if $structure =~ /(?:[0-9][.eE]|[-+][0-9])/;
	my $depth = 0;
	for my $char (split //, $structure) {
		$depth++ if $char eq '{' || $char eq '[';
		$depth-- if $char eq '}' || $char eq ']';
		return if $depth < 0 || $depth > 8;
	}
	return if $depth;
	my $data = eval { decode_json($raw) };
	return if $@ || !_keys_are($data, qw(v redirect sessions));
	my $version = _uint($data->{v}, 0);
	return unless defined($version) && $version eq '1';
	my $relay = _identity($data->{redirect}, 0) or return;
	return unless ref($data->{sessions}) eq 'ARRAY' && @{$data->{sessions}} <= MAX_SESSIONS;
	my @started_values = $raw =~ /"started"\s*:\s*("(?:[^"\\]|\\.)*"|[^,}\]\s]+)/g;
	return unless @started_values == 1 + @{$data->{sessions}};
	for my $value (@started_values) { return unless $value =~ /\A"[1-9][0-9]*"\z/ }
	my $count = @{$data->{sessions}};
	my %expected = (v => 1, redirect => 1, sessions => 1, pid => $count + 1, started => $count + 1, seq => $count + 1, observed_tick => $count + 1,
		kore_peer => $count, kore_local => $count, host => 2 * $count, port => 2 * $count, generation => $count, client => $count, epoch => $count,
		mode => $count, modal => $count, disconnected => $count);
	for my $key (keys %expected) {
		my $found = () = $raw =~ /"\Q$key\E"\s*:/g;
		return unless $found == $expected{$key};
	}
	my @sessions;
	for my $session (@{$data->{sessions}}) {
		return unless _keys_are($session, qw(kore_peer kore_local generation client mode modal disconnected));
		return unless _keys_are($session->{kore_peer}, qw(host port));
		return unless _keys_are($session->{kore_local}, qw(host port));
		my $host = $session->{kore_peer}{host};
		my $port = _uint($session->{kore_peer}{port}, 1);
		my $local_host = $session->{kore_local}{host};
		my $local_port = _uint($session->{kore_local}{port}, 1);
		my $generation = _uint($session->{generation}, 1);
		my $client = _identity($session->{client}, 1) or return;
		return unless defined($host) && !ref($host) && $host eq '127.0.0.1';
		return unless defined($local_host) && !ref($local_host) && $local_host eq '127.0.0.1';
		return unless defined($port) && $port <= 65535 && defined($local_port) && $local_port <= 65535 && defined($generation);
		for my $field (qw(mode modal disconnected)) { return if !defined($session->{$field}) || ref($session->{$field}) }
		return unless $session->{mode} =~ /\A(?:unknown|login|map|other)\z/;
		return unless $session->{modal} =~ /\A(?:unknown|present|absent)\z/;
		return unless $session->{disconnected} =~ /\A(?:unknown|yes)\z/;
		push @sessions, {
			host => $host, port => $port, local_host => $local_host, local_port => $local_port,
			generation => $generation, client => $client,
			mode => $session->{mode}, modal => $session->{modal}, disconnected => $session->{disconnected},
		};
	}
	return { relay => $relay, sessions => \@sessions };
}

sub _read {
	my ($path) = @_;
	my @stat = lstat($path);
	return unless @stat && -f _ && !-l _;
	open(my $file, '<:raw', $path) or return;
	my $raw = '';
	while (length($raw) <= MAX_BYTES) {
		my $remaining = MAX_BYTES + 1 - length($raw);
		my $read = read($file, my $chunk, $remaining);
		if (!defined($read)) { close($file); return }
		last if $read == 0;
		$raw .= $chunk;
	}
	close($file) or return;
	return if length($raw) > MAX_BYTES;
	return $raw;
}

sub poll {
	my ($self, $peer, $now, $tick) = @_;
	my $raw = _read($self->{path});
	$tick = windows_tick() unless defined($tick);
	return $self->observe($raw, $peer, $now, $tick);
}

sub observe {
	my ($self, $raw, $peer, $now, $tick) = @_;
	return $self->invalidate unless defined($now) && !ref($now) && $now =~ /\A[0-9]+(?:\.[0-9]+)?\z/;
	$tick = _uint($tick, 0);
	return $self->invalidate unless defined($tick) && $tick <= MAX_TICK;
	return $self->invalidate unless ref($peer) eq 'HASH' && defined($peer->{host}) && !ref($peer->{host}) && $peer->{host} eq '127.0.0.1';
	return $self->invalidate unless defined($peer->{local_host}) && !ref($peer->{local_host}) && $peer->{local_host} eq '127.0.0.1';
	my $port = _uint($peer->{port}, 1);
	my $local_port = _uint($peer->{local_port}, 1);
	my $socket = _uint($peer->{socket}, 1);
	return $self->invalidate unless defined($port) && $port <= 65535 && defined($local_port) && $local_port <= 65535 && defined($socket);
	my $data = _decode($raw) or return $self->invalidate;
	my @matches = grep { $_->{host} eq $peer->{host} && $_->{port} eq $port
		&& $_->{local_host} eq $peer->{local_host} && $_->{local_port} eq $local_port } @{$data->{sessions}};
	return $self->invalidate unless @matches == 1;
	my $session = $matches[0];
	my $relay = $data->{relay};
	my $client = $session->{client};
	my $relay_age = $tick >= $relay->{observed_tick} ? $tick - $relay->{observed_tick} : $tick + TICK_MODULUS - $relay->{observed_tick};
	my $client_age = $tick >= $client->{observed_tick} ? $tick - $client->{observed_tick} : $tick + TICK_MODULUS - $client->{observed_tick};
	return $self->invalidate if $relay_age >= MAX_TICK_AGE || $client_age >= MAX_TICK_AGE;
	my $identity = join(':', $socket, $peer->{host}, $port, $peer->{local_host}, $local_port, $relay->{pid}, $relay->{started},
		$session->{generation}, $client->{pid}, $client->{started}, $client->{epoch});
	return $self->invalidate if $session->{mode} eq 'unknown';
	my $client_value = join(':', @{$session}{qw(mode modal disconnected)});
	if (!defined($self->{identity}) || $self->{identity} ne $identity || (defined($self->{last_now}) && $now < $self->{last_now})) {
		$self->invalidate;
		@{$self}{qw(identity relay_seq relay_at client_seq client_at client_value last_now)} =
			($identity, $relay->{seq}, $now, $client->{seq}, $now, $client_value, $now);
		return unknown();
	}
	return $self->invalidate if $relay->{seq} < $self->{relay_seq} || $client->{seq} < $self->{client_seq};
	if ($client->{seq} == $self->{client_seq} && $client_value ne $self->{client_value}) {
		$self->invalidate;
		return { state => 'unknown', mode => 'unknown', modal => $session->{modal},
			disconnected => $session->{disconnected}, connection => 'unconfirmed' };
	}
	if ($relay->{seq} > $self->{relay_seq}) {
		@{$self}{qw(relay_seq relay_at relay_seen)} = ($relay->{seq}, $now, 1);
	}
	if ($client->{seq} > $self->{client_seq}) {
		@{$self}{qw(client_seq client_at client_seen client_value)} = ($client->{seq}, $now, 1, $client_value);
	}
	$self->{last_now} = $now;
	return $self->invalidate if $now - $self->{relay_at} >= $self->{ttl} || $now - $self->{client_at} >= $self->{ttl};
	return unknown() unless $self->{relay_seen} && $self->{client_seen};
	return {
		state => ($session->{modal} eq 'present' || $session->{disconnected} eq 'yes') ? 'unknown' : 'observed',
		mode => $session->{mode}, modal => $session->{modal}, disconnected => $session->{disconnected}, connection => 'unconfirmed',
	};
}

1;
