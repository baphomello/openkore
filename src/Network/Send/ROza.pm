package Network::Send::ROza;

use strict;
use base qw(Network::Send::Zero);
use Globals qw($bytesSent $char $npcsList %talk);
use Log qw(error);
use Network::PacketParser;
use Plugins;

# The injected DLL advertises each action it can run in the client as a "V"
# frame (M1, A1, T1, N1, J1, Z1, Y1) and executes the frame of the same
# letter: M move, A attack, T targeted skill, G ground skill, N NPC contact,
# J NPC continue, Z NPC close, Y NPC choice.

# The DLL rejects these too; checking here reports a refused cast as an error.
my %reserved_skill = map { $_ => 1 } 10000, 20000, 20001, 40000;
my %no_ground_skill = (%reserved_skill, map { $_ => 1 } 125, 220, 264, 2564);

sub sendToServer {
	my ($self, $packet) = @_;
	my $net = $self->{net};
	return unless defined($packet) && length($packet) && $net && $net->version == 1 && $net->serverAlive;
	$net->serverSend($packet);
	$bytesSent += length($packet);
}

sub _int {
	my ($value, $max, $min) = @_;
	return defined($value) && $value =~ /\A\d+\z/ && $value >= ($min // 0) && $value <= $max;
}

sub _actor {
	my ($id) = @_;
	return defined($id) && length($id) == 4 && $id ne "\0" x 4;
}

sub _skill {
	my ($skill, $level) = @_;
	return _int($skill, 65535, 1) && _int($level, 65535, 1) && !$reserved_skill{$skill};
}

# $payload is undef when the caller's arguments failed validation.
sub _native {
	my ($self, $capability, $kind, $payload, $action) = @_;
	my $net = $self->{net};
	return 1 if defined($payload) && $net && $net->can('hasCapability')
		&& $net->hasCapability($capability) && $net->sendFrame($kind, $payload);
	error "Native $action is unavailable or got invalid arguments; no packet was sent.\n", 'connection';
	return;
}

sub _unsupported {
	my ($action) = @_;
	error "Native $action is not supported through the client yet; no packet was sent.\n", 'connection';
	return;
}

sub sendMove {
	my ($self, $x, $y) = @_;
	return $self->_native('M1', 'M', _int($x, 1023) && _int($y, 1023) ? pack('v2', $x, $y) : undef, 'movement');
}

sub sendAction {
	my ($self, $target, $flag) = @_;
	my ($attack, $repeat) = (Network::PacketParser::ACTION_ATTACK(), Network::PacketParser::ACTION_ATTACK_REPEAT());
	return $self->SUPER::sendAction($target, $flag) unless defined($flag) && ($flag == $attack || $flag == $repeat);

	my %args = (monID => $target, flag => $flag);
	Plugins::callHook('packet_pre/sendAttack', \%args);
	return _unsupported('attack with a plugin-provided packet') if $args{return};

	my $valid = _actor($args{monID}) && defined($args{flag}) && ($args{flag} == $attack || $args{flag} == $repeat);
	return $self->_native('A1', 'A', $valid ? $args{monID} . pack('C', $args{flag} == $repeat ? 1 : 0) : undef, 'attack');
}

sub sendSkillUse {
	my ($self, $skill, $level, $target) = @_;
	my %args;
	Plugins::callHook('packet_pre/sendSkillUse', \%args);
	return _unsupported('skill with a plugin-provided packet') if $args{return};

	my $valid = _skill($skill, $level) && _actor($target);
	return $self->_native('T1', 'T', $valid ? pack('v2', $skill, $level) . $target : undef, 'targeted skill');
}

sub sendSkillUseLoc {
	my ($self, $skill, $level, $x, $y) = @_;
	my $valid = _skill($skill, $level) && !$no_ground_skill{$skill} && _int($x, 1023) && _int($y, 1023);
	return $self->_native('T1', 'G', $valid ? pack('v4', $skill, $level, $x, $y) : undef, 'ground skill');
}

sub sendSkillUseLocInfo { return _unsupported('ground skill with text') }

sub sendTalk {
	my ($self, $id) = @_;
	return _unsupported('NPC contact while a barter shop is open') if $char && $char->{barterShop};

	my $npc = $npcsList && $npcsList->getByID($id);
	my $valid = $npc && _actor($id) && _int($npc->{jobID}, 65535, 1);
	return unless $self->_native('N1', 'N', $valid ? $id . pack('v', $npc->{jobID}) : undef, 'NPC contact');
	delete @talk{qw(msg image)};
	return 1;
}

sub sendTalkContinue {
	my ($self, $id) = @_;
	return $self->_native('J1', 'J', _actor($id) ? $id : undef, 'NPC continuation');
}

sub sendTalkResponse {
	my ($self, $id, $response) = @_;
	my $valid = _actor($id) && _int($response, 254, 1);
	return unless $self->_native('Y1', 'Y', $valid ? $id . pack('C', $response) : undef, 'NPC choice');
	delete @talk{qw(msg image)};
	return 1;
}

sub sendTalkCancel {
	my ($self, $id) = @_;
	return $self->_native('Z1', 'Z', _actor($id) ? $id : undef, 'NPC close');
}

sub sendTalkNumber { return _unsupported('NPC number reply') }
sub sendTalkText   { return _unsupported('NPC text reply') }

1;
