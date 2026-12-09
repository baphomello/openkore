#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use File::Spec ();
use File::Temp qw(tempdir);
use Commands ();
use Globals ();
use Plugins ();

{
	package Local::StatusSocket;
	sub sockhost { $_[0]{local_host} }
	sub sockport { $_[0]{local_port} }
}
{
	package Local::StatusNet;
	sub version { 1 }
	sub clientAlive { $_[0]{alive} }
	sub clientPeerHost { $_[0]{host} }
	sub clientPeerPort { $_[0]{port} }
}

my $plugin_dir = File::Spec->rel2abs("$RealBin/../../plugins/stalkoreStatus");
my $module = File::Spec->catfile($plugin_dir, 'StalkoreTelemetry.pm');
my $plugin = File::Spec->catfile($plugin_dir, 'stalkoreStatus.pl');
require $module;
my $dir = File::Spec->rel2abs(tempdir(CLEANUP => 1));
my $peer = {host => '127.0.0.1', port => 34567, local_host => '127.0.0.1', local_port => 2350, socket => 123};

sub record {
	my (%args) = @_;
	my %defaults = (relay_pid => 11, relay_started => '123456789012345678', relay_seq => 1, relay_tick => 100000,
		host => '127.0.0.1', port => 34567, local_host => '127.0.0.1', local_port => 2350, generation => 3, client_pid => 22,
		client_started => '123456789012345679', client_seq => 1, client_epoch => 1, client_tick => 100000, mode => 'map',
		modal => 'unknown', disconnected => 'unknown', version => 1);
	my %v = (%defaults, %args);
	my $session = sprintf('{"kore_peer":{"host":"%s","port":%s},"kore_local":{"host":"%s","port":%s},"generation":%s,"client":{"pid":%s,"started":"%s","seq":%s,"epoch":%s,"observed_tick":%s},"mode":"%s","modal":"%s","disconnected":"%s"}',
		@v{qw(host port local_host local_port generation client_pid client_started client_seq client_epoch client_tick mode modal disconnected)});
	my $sessions = $v{duplicate} ? "$session,$session" : $v{empty} ? '' : $session;
	if ($v{other_local}) {
		my $other = $session;
		$other =~ s/"kore_local":\{"host":"127\.0\.0\.1","port":2350\}/"kore_local":{"host":"127.0.0.1","port":2351}/ or die 'local endpoint fixture missing';
		$sessions = "$session,$other";
	}
	return sprintf('{"v":%s,"redirect":{"pid":%s,"started":"%s","seq":%s,"observed_tick":%s},"sessions":[%s]}',
		@v{qw(version relay_pid relay_started relay_seq relay_tick)}, $sessions);
}

sub observer { return StalkoreTelemetry->new(directory => $dir) }
sub status {
	my ($observer, $raw, $at, $current_peer, $tick) = @_;
	$tick = 100000 unless defined($tick);
	return $observer->observe($raw, defined($current_peer) ? $current_peer : $peer, $at, $tick);
}
sub fresh {
	my $observer = observer();
	status($observer, record(), 100);
	status($observer, record(relay_seq => 2, client_seq => 2), 101);
	return $observer;
}

ok(!StalkoreTelemetry->new(directory => ''), 'empty directory does not enable the observer');
ok(!StalkoreTelemetry->new(directory => 'relative-directory'), 'relative directory is rejected');
ok(!StalkoreTelemetry->new(directory => "\\\\remote\\share"), 'network directory is rejected');
for my $type (2, 3, 6) {
	ok(StalkoreTelemetry::_directory_supported('C:\\Telemetry', 'MSWin32', sub { $type }), "Windows local drive type $type is accepted");
}
for my $type (0, 1, 4, 5, undef) {
	ok(!StalkoreTelemetry::_directory_supported('Z:\\Telemetry', 'MSWin32', sub { $type }), 'Windows unsupported or remote drive is rejected');
}
ok(!StalkoreTelemetry::_directory_supported('C:Telemetry', 'MSWin32', sub { 3 }), 'drive-relative path is rejected');
ok(!StalkoreTelemetry::_directory_supported('C:\\Telemetry', 'MSWin32', sub { die 'unavailable' }), 'unavailable drive API fails closed');
my $observer = observer();
is(status($observer, record(), 100)->{state}, 'unknown', 'first stored record is not trusted');
is(status($observer, record(relay_seq => 2), 101)->{state}, 'unknown', 'relay heartbeat alone is insufficient');
my $value = status($observer, record(relay_seq => 2, client_seq => 2), 102);
is($value->{state}, 'observed', 'both independent heartbeats establish an observation');
is($value->{mode}, 'map', 'map is reported as an observation');
is($value->{modal}, 'unknown', 'unknown modal is reported explicitly');
is($value->{disconnected}, 'unknown', 'unknown disconnection is reported explicitly');
is($value->{connection}, 'unconfirmed', 'observation never confirms connection or authorizes actions');
is(status($observer, record(relay_seq => 2, client_seq => 2), 105.99)->{state}, 'observed', 'lease remains valid before five seconds');
is(status($observer, record(relay_seq => 2, client_seq => 2), 106)->{state}, 'unknown', 'relay lease expires at five seconds');

$observer = observer();
status($observer, record(), 100);
status($observer, record(relay_seq => 2, client_seq => 2), 101);
is(status($observer, record(relay_seq => 3, client_seq => 2), 106)->{state}, 'unknown', 'client lease expires independently');

$observer = fresh();
$value = status($observer, record(relay_seq => 3, client_seq => 3, modal => 'present'), 102);
is($value->{state}, 'unknown', 'modal marks overall state unknown');
is($value->{mode}, 'map', 'modal does not erase separately observed mode');
is($value->{modal}, 'present', 'modal presence is reported');
is($value->{connection}, 'unconfirmed', 'modal observation does not authorize actions');
$value = status($observer, record(relay_seq => 4, client_seq => 4, modal => 'absent', disconnected => 'yes'), 103);
is($value->{state}, 'unknown', 'disconnection marks overall state unknown');
is($value->{disconnected}, 'yes', 'disconnection is reported separately');

$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3, relay_tick => 95001, client_tick => 95001), 102)->{state}, 'observed', 'samples remain fresh at 4999 milliseconds');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3, relay_tick => 95000), 102)->{state}, 'unknown', 'relay sample expires at 5000 milliseconds');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3, client_tick => 95000), 102)->{state}, 'unknown', 'client snapshot expires independently at 5000 milliseconds');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3, relay_tick => 100001), 102)->{state}, 'unknown', 'future relay tick is rejected');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3, client_tick => 100001), 102)->{state}, 'unknown', 'future client tick is rejected');
$observer = fresh();
is($observer->observe(record(relay_seq => 3, client_seq => 3), $peer, 102, undef)->{state}, 'unknown', 'missing Windows tick invalidates observation');
$observer = fresh();
is($observer->observe(record(relay_seq => 3, client_seq => 3), $peer, 102, 4294967296)->{state}, 'unknown', 'current Windows tick above u32 is rejected');
$observer = fresh();
is($observer->observe(record(relay_seq => 3, client_seq => 3), $peer, 102, -1)->{state}, 'unknown', 'negative current Windows tick is rejected');
$observer = fresh();
is($observer->observe(record(relay_seq => 3, client_seq => 3), $peer, 102, 100000.5)->{state}, 'unknown', 'fractional current Windows tick is rejected');
$observer = observer();
is(status($observer, record(relay_tick => 4294967290, client_tick => 4294967290), 100, $peer, 4294967290)->{state}, 'unknown', 'wraparound session starts unknown');
is(status($observer, record(relay_seq => 2, client_seq => 2, relay_tick => 4294967294, client_tick => 4294967294), 101, $peer, 3)->{state}, 'observed', 'modular age accepts a fresh sample across wraparound');
$observer = observer();
status($observer, record(relay_tick => 4294967295, client_tick => 4294967295), 100, $peer, 4294967295);
is(status($observer, record(relay_seq => 2, client_seq => 2, relay_tick => 0, client_tick => 0), 101, $peer, 0)->{state}, 'observed', 'zero is a valid sample tick at wraparound');

$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 2, mode => 'unknown'), 102)->{state}, 'unknown', 'explicit unknown invalidates even with unchanged client sequence');
is(status($observer, record(relay_seq => 4, client_seq => 2), 103)->{state}, 'unknown', 'unknown cannot be cleared by replaying a client sequence');
is(status($observer, record(relay_seq => 5, client_seq => 3), 104)->{state}, 'observed', 'new client and relay heartbeats reestablish observation');

$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 2, mode => 'login'), 102)->{state}, 'unknown', 'changed client values with unchanged sequence invalidate');
$observer = fresh();
$value = status($observer, record(relay_seq => 3, client_seq => 2, modal => 'present'), 102);
is($value->{state}, 'unknown', 'changed modal with unchanged sequence invalidates');
is($value->{modal}, 'present', 'unsafe modal is still shown as an observation');

for my $change (
	[record(relay_seq => 3, client_seq => 3, generation => 4), $peer, 'new generation'],
	[record(relay_seq => 3, client_seq => 3, client_started => '123456789012345680'), $peer, 'new client creation time'],
	[record(relay_seq => 3, client_seq => 2, client_epoch => 2), $peer, 'new client epoch with unchanged sequence'],
	[record(relay_seq => 3, client_seq => 3, relay_started => '123456789012345680'), $peer, 'new relay creation time'],
	[record(relay_seq => 3, client_seq => 3), { %$peer, socket => 124 }, 'new socket with reused peer port'],
	[record(relay_seq => 3, client_seq => 3, local_port => 2351), { %$peer, local_port => 2351 }, 'new local endpoint with reused peer'],
) {
	my ($raw, $changed_peer, $label) = @$change;
	$observer = fresh();
	is(status($observer, $raw, 102, $changed_peer)->{state}, 'unknown', "$label resets observation");
}
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 2, client_epoch => 2), 102)->{state}, 'unknown', 'new epoch invalidates even when unknown was not observed');
is(status($observer, record(relay_seq => 4, client_seq => 2, client_epoch => 2), 103)->{state}, 'unknown', 'new epoch requires a fresh client heartbeat');
is(status($observer, record(relay_seq => 5, client_seq => 3, client_epoch => 2), 104)->{state}, 'observed', 'new epoch becomes observable only after both heartbeats progress');
$observer = fresh();
is(status($observer, record(relay_seq => 1, client_seq => 3), 102)->{state}, 'unknown', 'decreasing relay sequence resets observation');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 1), 102)->{state}, 'unknown', 'decreasing client sequence resets observation');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3), 99)->{state}, 'unknown', 'backward monotonic clock resets observation');
$observer = fresh();
is($observer->observe(record(relay_seq => 3, client_seq => 3), undef, 102, 100000)->{state}, 'unknown', 'missing socket invalidates immediately');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3, local_port => 2351), 102)->{state}, 'unknown', 'wrong local endpoint does not match the socket');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3), 102, { %$peer, local_port => 2351 })->{state}, 'unknown', 'changed socket local port does not match an old record');
$observer = fresh();
is(status($observer, record(relay_seq => 3, client_seq => 3), 102, { %$peer, local_host => '127.0.0.2' })->{state}, 'unknown', 'non-loopback local host is rejected');
$observer = observer();
is(status($observer, record(other_local => 1), 100)->{state}, 'unknown', 'multiple peers start unknown');
is(status($observer, record(other_local => 1, relay_seq => 2, client_seq => 2), 101)->{state}, 'observed', 'full endpoint pair selects one of two sessions sharing a peer');

my @invalid = (
	['', 'empty record'],
	['{', 'truncated record'],
	[record(version => 2), 'unsupported version'],
	[record(relay_pid => 0), 'missing relay identity'],
	[record(client_pid => 0), 'missing client identity'],
	[record(generation => 0), 'missing connection generation'],
	[record(client_epoch => 0), 'zero client epoch'],
	[record(port => 65536), 'out-of-range port'],
	[record(host => '127.0.0.2'), 'unexpected peer host'],
	[record(local_port => 0), 'zero local port'],
	[record(local_port => 65536), 'out-of-range local port'],
	[record(local_host => '127.0.0.2'), 'unexpected local host'],
	[record(duplicate => 1), 'multiple matching sessions'],
	[record(empty => 1), 'no matching sessions'],
	[record(relay_seq => '9007199254740992'), 'relay sequence above exact limit'],
	[record(client_seq => '9007199254740992'), 'client sequence above exact limit'],
	[record(generation => '9007199254740992'), 'generation above exact limit'],
	[record(client_epoch => '9007199254740992'), 'client epoch above exact limit'],
	[record(relay_tick => '4294967296'), 'relay tick above u32'],
	[record(client_tick => '4294967296'), 'client tick above u32'],
	[record(relay_tick => '-1'), 'negative relay tick'],
	[record(client_tick => 'true'), 'boolean client tick'],
	[record(client_seq => '1e0'), 'exponential counter'],
	[record(client_seq => '1.0'), 'fractional counter'],
	[record(client_seq => '-1'), 'negative counter'],
	[record(client_seq => 'true'), 'boolean counter'],
	[record(mode => 'ready'), 'unexpected mode'],
	[record(modal => 'none'), 'unexpected modal'],
	[record(disconnected => 'no'), 'unsupported disconnection value'],
	[record(client_started => '0'), 'zero creation identity'],
	[record(client_started => '18446744073709551616'), 'creation identity above u64'],
	[' ' x 65537, 'oversized record'],
	['[' x 9 . '0' . ']' x 9, 'excessive nesting'],
);
my $extra = record(); $extra =~ s/"v":1/"v":1,"extra":1/; push @invalid, [$extra, 'unexpected field'];
my $duplicate = record(); $duplicate =~ s/"v":1/"v":1,"v":1/; push @invalid, [$duplicate, 'duplicate field'];
my $started_number = record(); $started_number =~ s/"started":"123456789012345678"/"started":123456789012345678/; push @invalid, [$started_number, 'numeric FILETIME'];
my $missing_epoch = record(); $missing_epoch =~ s/,"epoch":1//; push @invalid, [$missing_epoch, 'missing client epoch'];
my $missing_local = record(); $missing_local =~ s/,"kore_local":\{"host":"127\.0\.0\.1","port":2350\}//; push @invalid, [$missing_local, 'missing local endpoint'];
my $missing_relay_tick = record(); $missing_relay_tick =~ s/,"observed_tick":100000//; push @invalid, [$missing_relay_tick, 'missing relay tick'];
my $missing_client_tick = record(); $missing_client_tick =~ s/("epoch":1),"observed_tick":100000/$1/; push @invalid, [$missing_client_tick, 'missing client tick'];
for my $case (@invalid) {
	$observer = fresh();
	is(status($observer, $case->[0], 102)->{state}, 'unknown', "$case->[1] invalidates observation");
}

$observer = observer();
my $status_file = File::Spec->catfile($dir, 'redirect.json');
is($observer->poll($peer, 100, 100000)->{state}, 'unknown', 'missing file is unknown');
open(my $file, '>:raw', $status_file) or die $!; print {$file} record(); close($file) or die $!;
is($observer->poll($peer, 101, 100000)->{state}, 'unknown', 'first file observation waits for heartbeats');
open($file, '>:raw', $status_file) or die $!; print {$file} record(relay_seq => 2, client_seq => 2); close($file) or die $!;
is($observer->poll($peer, 102, 100000)->{state}, 'observed', 'file reader consumes a fresh record');
open($file, '>:raw', $status_file) or die $!; print {$file} '{'; close($file) or die $!;
is($observer->poll($peer, 103, 100000)->{state}, 'unknown', 'partial file invalidates the previous observation');
{
	my $polling = observer();
	my $tick = 100000;
	no warnings 'redefine';
	local *StalkoreTelemetry::_read = sub {
		$tick++;
		return record(relay_seq => $tick - 100000, client_seq => $tick - 100000, relay_tick => $tick, client_tick => $tick);
	};
	local *StalkoreTelemetry::windows_tick = sub { $tick };
	is($polling->poll($peer, 100)->{state}, 'unknown', 'file polling starts with an untrusted heartbeat');
	is($polling->poll($peer, 101)->{state}, 'observed', 'Windows tick is sampled after reading the file');
}

my $existing_hook = Plugins::hasHook('mainLoop_post');
{
	local $ENV{STALKORE_TELEMETRY_DIR};
	delete $ENV{STALKORE_TELEMETRY_DIR};
	Plugins::load($plugin);
	ok(!Plugins::registered('stalkoreStatus'), 'plugin is inactive without environment opt-in');
	ok(!exists($Commands::commands{stalkorestatus}), 'no command registered without opt-in');
	is(!!Plugins::hasHook('mainLoop_post'), !!$existing_hook, 'no loop hook added without opt-in');
}
{
	local $ENV{STALKORE_TELEMETRY_DIR} = $dir;
	Plugins::load($plugin);
	ok(Plugins::registered('stalkoreStatus'), 'plugin registers with opt-in');
	ok(exists($Commands::commands{stalkorestatus}), 'status command registered with opt-in');
	Plugins::unload('stalkoreStatus');
	ok(!exists($Commands::commands{stalkorestatus}), 'unload removes the command');
	is(!!Plugins::hasHook('mainLoop_post'), !!$existing_hook, 'unload removes the loop hook');
}
{
	local $ENV{STALKORE_TELEMETRY_DIR} = $dir;
	my $previous = {callback => sub {}, desc => ['existing']};
	local $Commands::commands{stalkorestatus} = $previous;
	my @diagnostics;
	no warnings 'redefine';
	local *Log::warning = sub { push @diagnostics, @_ };
	Plugins::load($plugin);
	is($Commands::commands{stalkorestatus}, $previous, 'command collision preserves existing callback');
	ok(!Plugins::registered('stalkoreStatus'), 'command collision leaves plugin inactive');
	like(join('', @diagnostics), qr/command or plugin name is already registered/, 'command collision retains its diagnostic');
}
{
	local $ENV{STALKORE_TELEMETRY_DIR} = $dir;
	Plugins::load($plugin);
	ok(Plugins::registered('stalkoreStatus'), 'plugin can be reloaded after a command collision');
	my $replacement = {callback => sub {}, desc => ['replacement']};
	$Commands::commands{stalkorestatus} = $replacement;
	Plugins::unload('stalkoreStatus');
	is($Commands::commands{stalkorestatus}, $replacement, 'unload preserves a command registered later by another plugin');
	delete $Commands::commands{stalkorestatus};
}
{
	local $ENV{STALKORE_TELEMETRY_DIR} = $dir;
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	for (1 .. 3) {
		Plugins::load($plugin);
		Plugins::unload('stalkoreStatus');
	}
	is_deeply(\@warnings, [], 'repeated load and unload emits no Perl warnings');
}
{
	local $ENV{STALKORE_TELEMETRY_DIR} = $dir;
	my $socket = bless {local_host => '127.0.0.1', local_port => 2350}, 'Local::StatusSocket';
	local $Globals::net = bless {alive => 1, host => '127.0.0.1', port => 34567, client => $socket}, 'Local::StatusNet';
	my $now = 100;
	my $tick = 100000;
	my @messages;
	no warnings 'redefine';
	local *StalkoreTelemetry::monotonic = sub { $now };
	local *StalkoreTelemetry::windows_tick = sub { $tick };
	local *Log::message = sub { push @messages, $_[0] };
	open($file, '>:raw', $status_file) or die $!; print {$file} record(); close($file) or die $!;
	Plugins::load($plugin);
	my $callback = $Commands::commands{stalkorestatus}{callback};
	$callback->();
	like($messages[-1], qr/state=unknown/, 'command starts with an unknown endpoint observation');
	$now = 101;
	open($file, '>:raw', $status_file) or die $!; print {$file} record(relay_seq => 2, client_seq => 2); close($file) or die $!;
	$callback->();
	like($messages[-1], qr/state=observed observed_mode=map.*connection=unconfirmed/, 'command observes a fresh full socket pair without confirming connection');
	$tick = undef;
	$callback->();
	like($messages[-1], qr/state=unknown/, 'command invalidates observation when the Windows clock is unavailable');
	$tick = 100000;
	$socket->{local_port} = 2351;
	$callback->();
	like($messages[-1], qr/state=unknown/, 'command invalidates observation when the socket local endpoint changes');
	Plugins::unload('stalkoreStatus');
}

done_testing();
