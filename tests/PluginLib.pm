package PluginLib;
use strict;
use FindBin;
sub import {
	# Point LMS_LIB at the LMS lib, architecture, and CPAN directories after
	# loading the test runner (LMS ships an older Test::More).
	unshift @INC, split(/:/, $ENV{LMS_LIB}) if $ENV{LMS_LIB};
	unshift @INC, sub {
		my ($hook, $name) = @_;
		return unless $name =~ m{\APlugins/TIDALConnect/(\w+\.pm)\z};
		open my $f, '<', "$FindBin::Bin/../$1" or return;
		return $f;
	};
}
1;
