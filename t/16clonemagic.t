# The embedded cloner copies only plain-data magic (CVE-2026-149919,
# https://github.com/cpan-authors/Clone/security/advisories/GHSA-2xg3-wx6v-w2jp):
# a clone_on_write copy of %ENV is not bound to the process, a copy of
# a UTF-8 string carries no stale length cache, and a copy of an XS
# object does not share its C data with the original.

use strict;
use warnings;
use Test::More;
use B ();

BEGIN {
	package Local::Foo;
	use Class::XSConstructor
		bar => { clone => 1 };
};

sub magic_types {
	my $obj = B::svref_2object( $_[0] );
	my $types = '';
	return $types unless $obj->isa( 'B::PVMG' );
	for ( my $mg = $obj->MAGIC; $mg; $mg = $mg->MOREMAGIC ) {
		$types .= $mg->TYPE;
	}
	return $types;
}

# Exit status of a child perl: 0 when $ENV{$name} is unset, 1 when it
# equals $want, 2 otherwise.
sub child_env {
	my ( $name, $want ) = @_;
	my $code = q{my $v = $ENV{$ARGV[0]}; exit( !defined $v ? 0 : $v eq $ARGV[1] ? 1 : 2 )};
	system $^X, q{-e}, $code, $name, defined $want ? $want : q{};
	return $? >> 8;
}

subtest 'a copy of %ENV is plain data' => sub {
	local $ENV{XSC_T_KEEP} = 'original';
	delete $ENV{XSC_T_NEW};

	my $obj = Local::Foo->new( bar => \%ENV );
	is( $obj->{bar}{XSC_T_KEEP}, 'original', 'copy holds the values' );
	is( magic_types( $obj->{bar} ), '', 'copy carries no env magic' );

	$obj->{bar}{XSC_T_NEW} = 'from-copy';
	ok( !exists $ENV{XSC_T_NEW}, 'store in the copy leaves %ENV alone' );
	is( child_env( 'XSC_T_NEW' ), 0, 'store in the copy: a child process does not see it' );

	$obj->{bar}{XSC_T_KEEP} = 'changed';
	is( $ENV{XSC_T_KEEP}, 'original', 'update in the copy leaves %ENV alone' );
	is( child_env( 'XSC_T_KEEP', 'original' ), 1, 'update in the copy: a child process sees the original' );

	delete $obj->{bar}{XSC_T_KEEP};
	is( $ENV{XSC_T_KEEP}, 'original', 'delete in the copy leaves %ENV alone' );
	is( child_env( 'XSC_T_KEEP', 'original' ), 1, 'delete in the copy: a child process still sees it' );

	delete $ENV{XSC_T_NEW};
};

subtest 'a copy of a UTF-8 string with a warm length cache' => sub {
	for my $n ( 5, 60, 1_000_000 ) {
		my $s   = "x" . ( "\x{e9}\x{2603}" x $n );
		my $len = length $s;
		my $idx = index $s, "\x{2603}";
		my $mid = substr $s, $n, 3;

		my $obj  = Local::Foo->new( bar => \$s );
		my $copy = $obj->{bar};
		ok( magic_types( $copy ) !~ /w/, "n=$n: copy carries no UTF-8 cache" );
		is( length( $$copy ), $len, "n=$n: length" );
		is( index( $$copy, "\x{2603}" ), $idx, "n=$n: index" );
		is( substr( $$copy, $n, 3 ), $mid, "n=$n: substr" );
		is( substr( $$copy, -2 ), "\x{e9}\x{2603}", "n=$n: substr from the end" );
		ok( $$copy eq $s, "n=$n: same content" );
	}
};

subtest 'a copy of an XS object does not share its C data' => sub {
	eval { require HTTP::XSHeaders; 1 }
		or plan skip_all => 'HTTP::XSHeaders not installed';

	my $h = HTTP::XSHeaders->new( A => 'original' );
	{
		my $obj = Local::Foo->new( bar => $h );
		is( magic_types( $obj->{bar} ), '', 'copy carries no extension magic' );
		isa_ok( $obj->{bar}, 'HTTP::XSHeaders' );
		eval { $obj->{bar}->header( A => 'changed' ) };
		is( $h->header( 'A' ), 'original', 'using the copy leaves the original alone' );
	}
	my @spray = map { 'S' x 48 } 1 .. 200;
	is( $h->header( 'A' ), 'original', 'original intact after the copy is freed' );
};

done_testing;
