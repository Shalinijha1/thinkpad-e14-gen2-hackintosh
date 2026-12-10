# cpubench.pl - the processor speed test that speedup.sh runs in macOS.
#
# The same file was run on Windows on this laptop; windows-result.txt next to it holds
# that result, so the two can be compared. The test is one fixed loop of whole-number
# sums: the best of 3 runs on one core, then 4 copies at once (the i3-1115G4 has
# 2 cores with 2 threads each). It prints the times in seconds, lower is faster:
#     single=0.428 multi4=0.846
# It reads and writes no files.
#
# Plain Perl 5 on purpose: it must run on the perl that macOS 15 ships (5.34) with no
# extra modules, so there is no "use v5.36", Moo or other CPAN module here.
use strict;
use warnings;
use Time::HiRes qw(time);

my $LOOPS  = 12_000_000;
my $TRIES  = 3;
my $COPIES = 4;

sub work {
    my $sum = 0;
    for my $i (1 .. $LOOPS) { $sum += $i % 7 }
    return $sum;
}

my $best = 9e9;
for (1 .. $TRIES) {
    my $start = time;
    work();
    my $took = time - $start;
    $best = $took if $took < $best;
}

my $start = time;
my @children;
for (1 .. $COPIES) {
    my $pid = fork();
    die "fork failed: $!\n" unless defined $pid;
    if ($pid == 0) { work(); exit 0 }
    push @children, $pid;
}
waitpid($_, 0) for @children;
printf "single=%.3f multi4=%.3f\n", $best, time - $start;
