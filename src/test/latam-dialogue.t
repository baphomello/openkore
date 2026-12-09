#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use Misc;
use Globals;
use Plugins;
use I18N;

my $dir = tempdir(CLEANUP => 1);
copy("$RealBin/../../plugins/LATAMTranslate/LATAMTranslate.pl", "$dir/LATAMTranslate.pl") or die $!;
open my $dictionary, '>:raw', "$dir/strings.json" or die $!;
print {$dictionary} '{"accent":"Espa\u00f1ol","simple":"Hello","second":"World","fmt":"Hi {0}","name":"Poring"}';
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

Plugins::unload('LATAMTranslate');
done_testing();
