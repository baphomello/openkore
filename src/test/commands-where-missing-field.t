#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Commands;

{
	package Local::WhereField;
	sub descString { 'Prontera' }
	sub baseName { 'prontera' }
}

my (@errors, @messages);
{
	no warnings 'redefine';
	local *Commands::error = sub { push @errors, $_[0] };
	local *Commands::message = sub { push @messages, $_[0] };
	local *Commands::calcPosition = sub { return { x => 127, y => 251 } };
	$Globals::char = {};
	$Globals::field = undef;
	my $ok = eval { Commands::run('where'); 1 };
	ok($ok, 'where survives a missing current map') or diag($@);
	like(join('', @errors), qr/location not yet available/i, 'reports unavailable location');
	is(scalar @messages, 0, 'does not print a partial location');
	@errors = (); @messages = ();
	$Globals::char = undef;
	$Globals::field = bless {}, 'Local::WhereField';
	$ok = eval { Commands::run('where'); 1 };
	ok($ok, 'where survives an unavailable character') or diag($@);
	like(join('', @errors), qr/location not yet available/i, 'retains unavailable-character diagnostic');
	is(scalar @messages, 0, 'does not print location without a character');
	@errors = (); @messages = ();
	$Globals::field = undef;
	$ok = eval { Commands::run('where'); 1 };
	ok($ok, 'where survives both unavailable character and map') or diag($@);
	like(join('', @errors), qr/location not yet available/i, 'retains diagnostic without character and map');
	is(scalar @messages, 0, 'does not print location without character and map');
	@errors = (); @messages = ();
	$Globals::char = {};
	$Globals::field = bless {}, 'Local::WhereField';
	$ok = eval { Commands::run('where'); 1 };
	ok($ok, 'where works with a loaded map and character') or diag($@);
	is(join('', @messages), "Location: Prontera : (baseName: prontera) : 127, 251\n", 'prints map and coordinates');
	is(scalar @errors, 0, 'reports no error with a loaded map');
	@errors = (); @messages = ();
	$ok = eval { Commands::run('where extra'); 1 };
	ok($ok, 'extra command arguments do not change where behavior') or diag($@);
	is(join('', @messages), "Location: Prontera : (baseName: prontera) : 127, 251\n", 'preserves existing handling of extra arguments');
	is(scalar @errors, 0, 'extra arguments do not produce an error');
}
done_testing();
