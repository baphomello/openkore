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
use MIME::Base64 qw(encode_base64);
use Misc;
use Globals;
use Plugins;
use Actor;

my $dir = tempdir(CLEANUP => 1);
copy("$RealBin/../../plugins/LATAMTranslate/LATAMTranslate.pl", "$dir/LATAMTranslate.pl") or die $!;
sub write_dictionary {
	my ($name, $contents) = @_;
	open my $dictionary, '>:raw', "$dir/$name" or die $!;
	print {$dictionary} $contents;
	close $dictionary;
}
sub actor_name {
	my ($name) = @_;
	my $actor = Actor->new('NPC');
	$actor->{ID} = pack('V', 7);
	$actor->setName($name);
	return $actor->name;
}
my $token = "\x1ctest-key\x1c";
write_dictionary('zero.json', '{"test-key":"Test NPC"}');
write_dictionary('strings.json', '{"test-key":"ROla NPC","accent":"a\u00e7\u00e3o","fmt":"Hello {0}","part":"Poring"}');
$Globals::config{master} = 'Synthetic Zero';
$Globals::masterServers{'Synthetic Zero'} = {serverType => 'ZeroAmericas'};
$Globals::config{zeroAmericasTranslationFile} = "$dir/zero.json";
Plugins::load("$dir/LATAMTranslate.pl");
is(actor_name($token), 'Test NPC', 'actor name resolves from the configured Zero dictionary');
is(actor_name("\x1cmissing\x1c"), "\x1cmissing\x1c", 'unknown token is preserved');
is(actor_name('Ordinary name'), 'Ordinary name', 'ordinary name is unchanged');
is(actor_name("prefix $token suffix"), 'prefix Test NPC suffix', 'token resolves in surrounding text');
ok(!Plugins::hasHook('packet_pre/npc_talk'), 'Zero profile does not alter dialogue hooks');

$Globals::masterServers{'Synthetic Zero'} = {serverType => 'ROza'};
Plugins::callHook('start3');
is(actor_name($token), 'Test NPC', 'ROza accepts the earlier dictionary setting');
write_dictionary('roza.json', '{"test-key":"Canonical"}');
$Globals::config{rozaTranslationFile} = "$dir/roza.json";
Plugins::callHook('start3');
is(actor_name($token), 'Canonical', 'ROza prefers the canonical setting');
$Globals::config{rozaTranslationFile} = '';
Plugins::callHook('start3');
is(actor_name($token), $token, 'an explicitly empty canonical setting disables fallback');
delete $Globals::config{rozaTranslationFile};
Plugins::callHook('start3');
is(actor_name($token), 'Test NPC', 'legacy setting works after canonical setting is removed');
my @csv = ('') x 16;
$csv[0] = 'test-key';
$csv[7] = encode_base64(encode('UTF-8', 'Poring sintético 🌟'), '');
write_dictionary('synthetic.csv', join(',', @csv) . "\n");
my $tool = "$RealBin/../../tools/roza-actor-dictionary.pl";
my $status = system($^X, $tool, '--lang', 'pt', '--output', "$dir/generated.json", "$dir/synthetic.csv");
is($status, 0, 'synthetic client CSV converts to external dictionary');
$Globals::config{rozaTranslationFile} = "$dir/generated.json";
Plugins::callHook('start3');
is(actor_name($token), 'Poring sintético 🌟', 'ROza loads converted Unicode dictionary');
delete $Globals::config{rozaTranslationFile};
$Globals::masterServers{'Synthetic Zero'} = {serverType => 'ZeroAmericas'};
Plugins::callHook('start3');

write_dictionary('zero.json', '{"test-key":"\u00e1rvore"}');
Plugins::callHook('start3');
is(actor_name($token), 'árvore', 'reload reads escaped UTF-8 text');

write_dictionary('zero.json', encode('UTF-8', '{"test-key":"ação"}'));
Plugins::callHook('start3');
is(actor_name($token), 'ação', 'reload reads literal UTF-8 text');

write_dictionary('zero.json', encode('UTF-8', '{"test-key":"新しい 🌟"}'));
Plugins::callHook('start3');
is(actor_name($token), '新しい 🌟', 'reload reads multibyte Unicode');

write_dictionary('zero.json', '{"test-key":"Espa\u00f1ol"}');
Plugins::callHook('start3');
is(actor_name($token), 'Español', 'reload replaces the previous locale');

write_dictionary('zero-pt.json', '{"test-key":"Ol\u00e1"}');
$Globals::config{zeroAmericasTranslationFile} = "$dir/zero-pt.json";
Plugins::callHook('start3');
is(actor_name($token), 'Olá', 'changing dictionary path changes locale');

delete $Globals::config{zeroAmericasTranslationFile};
Plugins::callHook('start3');
is(actor_name($token), $token, 'missing file setting never falls back to ROla');

$Globals::config{zeroAmericasTranslationFile} = "$dir/missing.json";
Plugins::callHook('start3');
is(actor_name($token), $token, 'unreadable file preserves tokens');

write_dictionary('zero.json', '{invalid json');
$Globals::config{zeroAmericasTranslationFile} = "$dir/zero.json";
Plugins::callHook('start3');
is(actor_name($token), $token, 'invalid dictionary preserves tokens');

write_dictionary('zero.json', '{"test-key":null}');
Plugins::callHook('start3');
is(actor_name($token), $token, 'null translation preserves the token');

write_dictionary('zero.json', '{"test-key":["not a name"]}');
Plugins::callHook('start3');
is(actor_name($token), $token, 'non-string translation preserves the token');

write_dictionary('zero.json', '{"test-key":""}');
Plugins::callHook('start3');
is(actor_name($token), $token, 'empty translation preserves the token');

write_dictionary('zero.json', '{"test-key":"Recovered"}');
Plugins::callHook('start3');
is(actor_name($token), 'Recovered', 'a valid reload recovers after an invalid dictionary');

$Globals::masterServers{'Synthetic Zero'} = {serverType => 'Other'};
Plugins::callHook('start3');
is(actor_name($token), $token, 'other server profiles are not affected');

$Globals::masterServers{'Synthetic Zero'} = {serverType => 'ROla'};
Plugins::callHook('start3');
is(actor_name($token), 'ROla NPC', 'ROla keeps its bundled dictionary');
ok(Plugins::hasHook('packet_pre/npc_talk'), 'ROla keeps dialogue hooks');
is(actor_name("\x1caccent\x1c"), 'ação', 'ROla still decodes UTF-8 names');
is(actor_name("\x1cfmt\x1dPoring\x1c"), 'Hello Poring', 'ROla still resolves composite tokens');
is(actor_name("\x1cfmt\x1d\x1cpart\x1c\x1c"), 'Hello Poring', 'ROla still resolves nested tokens');
is(actor_name("\x1cmissing\x1c"), "\x1cmissing\x1c", 'ROla still preserves unresolved actor names');
my $dialog = {msg => "\x1cmissing\x1c"};
Plugins::callHook('packet_pre/npc_talk', $dialog);
is($dialog->{msg}, '[MISSING:missing]', 'ROla keeps its unresolved dialogue behavior');
write_dictionary('strings.json', '{"test-key":"Reloaded ROla"}');
Plugins::callHook('start3');
is(actor_name($token), 'Reloaded ROla', 'ROla reloads its own dictionary');

$Globals::masterServers{'Synthetic Zero'} = {serverType => 'ZeroAmericas'};
delete $Globals::config{zeroAmericasTranslationFile};
Plugins::callHook('start3');
is(actor_name($token), $token, 'switching from ROla to Zero without a file does not reuse the ROla cache');
$Globals::config{zeroAmericasTranslationFile} = "$dir/missing.json";
Plugins::callHook('start3');
is(actor_name($token), $token, 'switching from ROla to Zero with unreadable file does not reuse the ROla cache');
$Globals::masterServers{'Synthetic Zero'} = {serverType => 'ROla'};
Plugins::callHook('start3');
is(actor_name($token), 'Reloaded ROla', 'ROla recovers after switching profiles');

Plugins::unload('LATAMTranslate');
is(actor_name($token), $token, 'unloading removes the name hook');
done_testing();
