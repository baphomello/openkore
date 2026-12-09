#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use Encode qw(encode);
use Misc;
use Globals;
use Plugins;
use I18N;
use Network::Receive;
use Actor;

my $dir = tempdir(CLEANUP => 1);
copy("$RealBin/../../plugins/LATAMTranslate/LATAMTranslate.pl", "$dir/LATAMTranslate.pl") or die $!;
open my $dictionary, '>:raw', "$dir/strings.json" or die $!;
print {$dictionary} '{"accent":"Espa\u00f1ol","cjk":"\u65b0\u3057\u3044","simple":"Hello","second":"World","fmt":"Hi {0}","fmt2":"{0} + {1}","fmtuni":"Ol\u00e1 {0}","name":"Poring"}';
close $dictionary or die $!;
$Globals::config{master} = 'Synthetic ROla';
$Globals::masterServers{'Synthetic ROla'} = {serverType => 'ROla'};
$Globals::masterServer = {serverType => 'ROla', serverEncoding => 'UTF-8'};
Plugins::load("$dir/LATAMTranslate.pl");

my $responses = ['Café', "\x1caccent\x1c", 'Plain', "\x1cfmt\x1d\x1cname\x1c\x1c", "\x1cmissing\x1c", '新しい 🌟', "Café: \x1csimple\x1c"];
Plugins::callHook('pre/npc_talk_responses', {responses => $responses});
is($responses->[0], 'Café', 'ordinary Unicode response remains unchanged');
is($responses->[1], 'Español', 'Unicode token is translated');
is($responses->[2], 'Plain', 'ASCII response remains unchanged');
is($responses->[3], 'Hi Poring', 'nested token response is translated');
is($responses->[4], '[MISSING:missing]', 'missing response keeps existing marker');
is($responses->[5], '新しい 🌟', 'multibyte response remains unchanged');
is($responses->[6], 'Café: Hello', 'Unicode text around a token is preserved');

my $receiver = Network::Receive->create(undef, 'ROla');
sub dialogue_snapshot {
	my ($msg) = @_;
	my $packet = pack('vvV', 0x00B4, 9 + length($msg), 7) . $msg . "\0";
	local %Network::Receive::talk;
	local %Network::Receive::ai_v;
	my $rendered;
	my $event;
	my $hook = Plugins::addHook('npc_talk', sub { $event = $_[1]{msg} });
	no warnings 'redefine';
	local *Network::Receive::autoNpcTalk = sub {};
	local *Network::Receive::getNPCName = sub { 'NPC' };
	local *Network::Receive::message = sub { $rendered = $_[0] };
	my $ok = eval { $receiver->parse($packet, $receiver); 1 };
	my $error = $@;
	Plugins::delHook($hook);
	die $error unless $ok;
	return {} unless defined $rendered;
	$rendered =~ s/\ANPC: //;
	$rendered =~ s/\n\z//;
	return {rendered => $rendered, stored => $Network::Receive::talk{msg}, event => $event};
}
sub display_dialogue { return dialogue_snapshot($_[0])->{rendered} }
is(display_dialogue(encode('UTF-8', 'Café')), 'Café', 'dialogue without tokens preserves Unicode');
is(display_dialogue("\x1csimple\x1c"), 'Hello', 'ASCII dialogue token is translated');
is(display_dialogue("\x1caccent\x1c"), 'Español', 'Unicode dialogue token is translated');
is(display_dialogue(encode('UTF-8', 'Café ') . "\x1caccent\x1c"), 'Café Español', 'Unicode surrounding dialogue token is preserved');
is(display_dialogue("\x1cfmt\x1d\x1cname\x1c\x1c"), 'Hi Poring', 'nested dialogue token is translated');
is(display_dialogue("\x1cmissing\x1c"), '[MISSING:missing]', 'missing dialogue token keeps existing marker');
my $snapshot = dialogue_snapshot("\x1caccent\x1c");
is($snapshot->{stored}, 'Español', 'translated dialogue is stored for later use');
is($snapshot->{event}, 'Español', 'dialogue hook receives translated Unicode');
my $conversion_calls = 0;
my $conversion_hook = Plugins::addHook('bytesToString', sub { $conversion_calls++ });
display_dialogue("\x1caccent\x1c");
Plugins::delHook($conversion_hook);
is($conversion_calls, 1, 'dialogue invokes the normal decode hook once');
my $joined = "\x1csimple\x1c / \x1csecond\x1c";
is(display_dialogue($joined), 'Hello / World', 'separate dialogue tokens are translated independently');
is(display_dialogue("\x1csimple\x1c\x1csecond\x1c"), 'HelloWorld', 'adjacent dialogue tokens are translated independently');
is(display_dialogue("\x1cfmt\x1d\x1cname\x1c\x1c / \x1csecond\x1c"), 'Hi Poring / World', 'nested token does not consume following token');
is(display_dialogue("\x1csimple\x1c / \x1cfmt\x1d\x1cname\x1c\x1c"), 'Hello / Hi Poring', 'simple token does not consume nested token');
is(display_dialogue("\x1cfmt2\x1d\x1cname\x1c\x1d\x1csecond\x1c\x1c"), 'Poring + World', 'composite token preserves multiple nested parameters');
is(display_dialogue("\x1cfmtuni\x1d\x1cname\x1c\x1c"), 'Olá Poring', 'composite template preserves Unicode');
is(display_dialogue(encode('UTF-8', "\x1cfmt\x{2194}\x1cname\x1c\x1c")), 'Hi Poring', 'alternate composite delimiter is preserved');
is(display_dialogue("\x1cfmt\x1d\x1cname\x1c\x1c\x1cfmt\x1d\x1csecond\x1c\x1c"), 'Hi PoringHi World', 'adjacent composite tokens remain separate');
is(display_dialogue("\x1cmissing\x1c / \x1csimple\x1c"), '[MISSING:missing] / Hello', 'missing and known dialogue tokens remain separate');
is(display_dialogue("prefix \x1csimple"), "prefix \x1csimple", 'incomplete token remains unchanged');
my $actor = Actor->new('NPC');
$actor->{ID} = pack('V', 7);
$actor->setName($joined);
is($actor->name, 'Hello / World', 'separate actor tokens are translated independently');
my $multiple_responses = [$joined];
Plugins::callHook('pre/npc_talk_responses', {responses => $multiple_responses});
is($multiple_responses->[0], 'Hello / World', 'separate response tokens are translated independently');
for my $hook (qw(packet_pre/public_chat packet_pre/local_broadcast packet_pre/system_chat)) {
	my $chat = {message => $joined};
	Plugins::callHook($hook, $chat);
	is($chat->{message}, 'Hello / World', "$hook translates separate tokens");
}
{
	local $LATAMTranslate::questList = {1 => {missions => {2 => {mob_name => $joined}}}};
	Plugins::callHook('quest_mission_added', {questID => 1, mission_id => 2});
	is($LATAMTranslate::questList->{1}{missions}{2}{mob_name}, 'Hello / World', 'quest mission translates separate tokens');
}
$Globals::masterServer->{serverEncoding} = 'Western';
my $cjk_result = eval { local $SIG{__DIE__}; display_dialogue("\x1ccjk\x1c") };
is($cjk_result, '新しい', 'translation may contain characters outside server encoding');
$Globals::masterServer->{serverEncoding} = 'UTF-8';

Plugins::unload('LATAMTranslate');
is(display_dialogue(encode('UTF-8', 'Café')), 'Café', 'dialogue without plugin is unchanged');
is(display_dialogue("\x1caccent\x1c"), "\x1caccent\x1c", 'dialogue without plugin keeps tokens');
done_testing();
