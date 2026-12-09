package stalkoreStatus;

use strict;
use warnings;
use Commands ();
use File::Spec ();
use Globals ();
use Log ();
use Plugins ();
use Scalar::Util ();

my ($observer, $command, $hooks, $last_poll);
my $last = { state => 'unknown', mode => 'unknown', modal => 'unknown', disconnected => 'unknown', connection => 'unconfirmed' };

my $peer = sub {
	my $net = $Globals::net;
	return unless ref($net);
	my $result = eval {
		return unless $net->can('version') && $net->version == 1 && $net->can('clientAlive') && $net->clientAlive;
		return unless $net->can('clientPeerHost') && $net->can('clientPeerPort');
		my $socket = $net->{client};
		return unless ref($socket) && $socket->can('sockhost') && $socket->can('sockport');
		return { host => $net->clientPeerHost, port => $net->clientPeerPort,
			local_host => $socket->sockhost, local_port => $socket->sockport, socket => Scalar::Util::refaddr($socket) };
	};
	return $@ ? undef : $result;
};

my $update = sub {
	my ($force) = @_;
	return unless $observer;
	my $now = StalkoreTelemetry::monotonic();
	if (!defined($now)) {
		$last = $observer->invalidate;
		undef $last_poll;
		return;
	}
	return if !$force && defined($last_poll) && $now >= $last_poll && $now - $last_poll < 0.5;
	$last_poll = $now;
	$last = $observer->poll($peer->(), $now);
};

my $on_loop = sub { $update->(0) };

my $on_command = sub {
	$update->(1);
	Log::message sprintf("Stalkore telemetry (read-only): state=%s observed_mode=%s modal=%s disconnected=%s connection=%s\n",
		@{$last}{qw(state mode modal disconnected connection)}), 'info';
};

my $unload = sub {
	my $current = $Commands::commands{stalkorestatus};
	Commands::unregister($command) if $command && ref($current) eq 'HASH'
		&& ref($current->{callback}) eq 'CODE' && Scalar::Util::refaddr($current->{callback}) == Scalar::Util::refaddr($on_command);
	Plugins::delHooks($hooks) if $hooks;
	undef $command;
	undef $hooks;
	undef $observer;
	undef $last_poll;
};

if (defined($ENV{STALKORE_TELEMETRY_DIR}) && length($ENV{STALKORE_TELEMETRY_DIR})) {
	if (exists($Commands::commands{stalkorestatus}) || Plugins::registered('stalkoreStatus')) {
		Log::warning "Stalkore telemetry was not enabled because its command or plugin name is already registered.\n";
	} else {
		my $module = File::Spec->rel2abs(File::Spec->catfile($Plugins::current_plugin_folder, 'StalkoreTelemetry.pm'));
		my $loaded = eval { require $module; 1 };
		if (!$loaded || !($observer = StalkoreTelemetry->new(directory => $ENV{STALKORE_TELEMETRY_DIR}))) {
			Log::warning "Stalkore telemetry was not enabled because its local observer is unavailable.\n";
		} elsif (Plugins::register('stalkoreStatus', 'Read-only Stalkore session telemetry', $unload, $unload)) {
			$command = Commands::register(['stalkorestatus', 'Show read-only Stalkore telemetry', $on_command]);
			$hooks = Plugins::addHooks(['mainLoop_post', $on_loop]);
		}
	}
}

1;
