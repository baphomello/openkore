package Network::Send::ROza::Client20261207;

use strict;
use base qw(Network::Send::Zero);
use Globals qw($net $npcsList $char %talk);
use Log qw(error);
use Network::PacketParser;
use Plugins;

sub sendMove {
    my ($self, $x, $y) = @_;
    if (!$net || !$net->can('sendNativeMove') || !$net->sendNativeMove($x, $y)) {
        error "Native movement is unavailable; no movement packet was sent.\n", 'connection';
        return;
    }
    return 1;
}

sub sendAction {
    my ($self, $target, $flag) = @_;
    return $self->SUPER::sendAction($target, $flag)
        unless defined($flag) && ($flag == Network::PacketParser::ACTION_ATTACK()
            || $flag == Network::PacketParser::ACTION_ATTACK_REPEAT());
    my %args = (monID => $target, flag => $flag);
    Plugins::callHook('packet_pre/sendAttack', \%args);
    if ($args{return}) {
        error "Native attack cannot use a plugin-provided raw packet.\n", 'connection';
        return;
    }
    $flag = $args{flag};
    if (!defined($flag) || ($flag != Network::PacketParser::ACTION_ATTACK()
        && $flag != Network::PacketParser::ACTION_ATTACK_REPEAT())) {
        error "Native attack rejected an invalid action type.\n", 'connection';
        return;
    }
    my $repeat = $flag == Network::PacketParser::ACTION_ATTACK_REPEAT() ? 1 : 0;
    if (!$net || !$net->can('sendNativeAttack') || !$net->sendNativeAttack($args{monID}, $repeat)) {
        error "Native attack is unavailable; no attack packet was sent.\n", 'connection';
        return;
    }
    return 1;
}

sub sendSkillUse {
    my ($self, $skill, $level, $target) = @_;
    my %args;
    Plugins::callHook('packet_pre/sendSkillUse', \%args);
    if ($args{return}) {
        error "Native skills cannot use a plugin-provided raw packet.\n", 'connection';
        return;
    }
    if (!$net || !$net->can('sendNativeSkillTarget') || !$net->sendNativeSkillTarget($skill, $level, $target)) {
        error "Native targeted skill is unavailable; no skill packet was sent.\n", 'connection';
        return;
    }
    return 1;
}

sub sendSkillUseLoc {
    my ($self, $skill, $level, $x, $y) = @_;
    if (!$net || !$net->can('sendNativeSkillGround') || !$net->sendNativeSkillGround($skill, $level, $x, $y)) {
        error "Native ground skill is unavailable or requires extra client data; no skill packet was sent.\n", 'connection';
        return;
    }
    return 1;
}

sub sendSkillUseLocInfo {
    error "Ground skills that require text are not yet supported through the client.\n", 'connection';
    return;
}

sub sendTalk {
    my ($self, $id) = @_;
    if ($char && $char->{barterShop}) {
        error "Native NPC contact is unavailable while a barter shop is open.\n", 'connection';
        return;
    }
    my $npc = $npcsList && $npcsList->getByID($id);
    if (!$npc || !$net || !$net->can('sendNativeNpcContact')
        || !$net->sendNativeNpcContact($id, $npc->{jobID})) {
        error "Native NPC contact is unavailable; no contact packet was sent.\n", 'connection';
        return;
    }
    delete $talk{msg};
    delete $talk{image};
    return 1;
}

sub _unsupportedNpcReply {
    error "Native NPC dialogue replies are not yet supported; no reply packet was sent.\n", 'connection';
    return;
}

sub sendTalkContinue {
    my ($self, $id) = @_;
    if (!$net || !$net->can('sendNativeNpcAdvance') || !$net->sendNativeNpcAdvance($id)) {
        error "Native NPC continuation is unavailable; no reply packet was sent.\n", 'connection';
        return;
    }
    return 1;
}
sub sendTalkResponse {
    my ($self, $id, $response) = @_;
    if (!$net || !$net->can('sendNativeNpcChoose') || !$net->sendNativeNpcChoose($id, $response)) {
        error "Native NPC choice is unavailable; no reply packet was sent.\n", 'connection';
        return;
    }
    delete $talk{msg};
    delete $talk{image};
    return 1;
}
sub sendTalkCancel {
    my ($self, $id) = @_;
    if (!$net || !$net->can('sendNativeNpcClose') || !$net->sendNativeNpcClose($id)) {
        error "Native NPC close is unavailable; no reply packet was sent.\n", 'connection';
        return;
    }
    return 1;
}
sub sendTalkNumber   { return _unsupportedNpcReply() }
sub sendTalkText     { return _unsupportedNpcReply() }

1;
