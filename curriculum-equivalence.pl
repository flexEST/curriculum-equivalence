#!/usr/bin/env perl
use strict;
use warnings;
use Getopt::Long qw(GetOptions);
use JSON::PP;
use B qw(svref_2object SVp_IOK);

my $json = JSON::PP->new->utf8->canonical->pretty;
my ($path, $target, $help);
my $usage = "Usage: perl curriculum-equivalence.pl --input fixture.json --target PLAN_VERSION\n";
Getopt::Long::Configure(qw(no_ignore_case no_auto_abbrev));
if (!GetOptions('input=s' => \$path, 'target=s' => \$target, 'help' => \$help) || @ARGV) {
    print STDERR $usage; exit 2;
}
if ($help) { print $usage; exit 0 }
if (!defined $path || !defined $target) { print STDERR $usage; exit 2 }

sub fail { die "$_[0]\n" }
sub object {
    my ($item, $where, @fields) = @_;
    fail("$where has missing or unknown fields") unless ref $item eq 'HASH'
        && keys(%$item) == @fields && !grep { !exists $item->{$_} } @fields;
}
sub array {
    my ($item, $where) = @_;
    fail("$where must be an array") unless ref $item eq 'ARRAY';
}
sub token {
    my ($item, $where) = @_;
    fail("$where must be an ASCII identifier") unless defined $item && !ref $item
        && $item =~ /\A[A-Za-z][A-Za-z0-9_.-]{0,59}\z/;
}
sub credits {
    my ($item, $where) = @_;
    fail("$where credits must be an integer from 1 to 240")
        unless defined($item) && !ref($item) && svref_2object(\$item)->FLAGS & SVp_IOK
        && $item >= 1 && $item <= 240;
}
sub result_for {
    my ($requirement, $attempt) = @_;
    my $versions = $requirement->{by_course}{$attempt->{course}};
    return undef unless $versions;
    return 'incompatible_version' unless $versions->{$attempt->{version}};
    return 'not_passed' if $attempt->{result} ne 'passed';
    return 'insufficient_credits' if $attempt->{credits} < $requirement->{minimum_credits};
    return 'eligible';
}

# Reassign via an augmenting path whenever possible so a shared eligible
# course doesn't block a requirement that has no alternative.
sub assign {
    my ($id, $edges, $claims, $seen) = @_;
    for my $attempt (@{$edges->{$id}}) {
        next if $seen->{$attempt}++;
        if (!exists $claims->{$attempt} || assign($claims->{$attempt}, $edges, $claims, $seen)) {
            $claims->{$attempt} = $id;
            return 1;
        }
    }
    return 0;
}

sub audit {
    my ($data) = @_;
    token($target, 'target');
    object($data, 'fixture', qw(plans attempts));
    array($data->{plans}, 'plans');
    array($data->{attempts}, 'attempts');
    my (%plans, %attempts, %attempt_courses);
    for my $i (0 .. $#{$data->{plans}}) {
        my ($plan, $where) = ($data->{plans}[$i], 'plan #' . ($i + 1));
        object($plan, $where, qw(version requirements));
        token($plan->{version}, "$where version");
        fail("$where duplicates a plan version") if exists $plans{$plan->{version}};
        array($plan->{requirements}, "$where requirements");
        fail("$where has no requirements") unless @{$plan->{requirements}};
        my %requirements;
        for my $j (0 .. $#{$plan->{requirements}}) {
            my ($row, $place) = ($plan->{requirements}[$j], "$where requirement #" . ($j + 1));
            object($row, $place, qw(id minimum_credits accepts));
            token($row->{id}, "$place id");
            credits($row->{minimum_credits}, $place);
            fail("$place repeats a requirement ID") if exists $requirements{$row->{id}};
            array($row->{accepts}, "$place accepts");
            fail("$place accepts no course versions") unless @{$row->{accepts}};
            my %accepted;
            for my $option (@{$row->{accepts}}) {
                object($option, "$place equivalence", qw(course version));
                token($option->{course}, "$place course");
                token($option->{version}, "$place version");
                fail("$place repeats a course-version pair") if $accepted{$option->{course}}{$option->{version}}++;
            }
            $requirements{$row->{id}} = { %$row, by_course => \%accepted };
        }
        $plans{$plan->{version}} = \%requirements;
    }
    fail('target plan version was not found') unless exists $plans{$target};
    for my $i (0 .. $#{$data->{attempts}}) {
        my ($row, $where) = ($data->{attempts}[$i], 'attempt #' . ($i + 1));
        object($row, $where, qw(id course version credits result));
        token($row->{$_}, "$where $_") for qw(id course version);
        credits($row->{credits}, $where);
        fail("$where result must be passed or failed")
            unless defined $row->{result} && !ref $row->{result} && $row->{result} =~ /\A(?:passed|failed)\z/;
        fail("$where repeats an attempt ID") if exists $attempts{$row->{id}};
        fail("$where repeats a course; normalize transcript repeats first")
            if $attempt_courses{$row->{course}}++;
        $attempts{$row->{id}} = $row;
    }

    my $requirements = $plans{$target};
    my (%eligibility, %rejections, %claims, %allocated);
    for my $id (sort keys %$requirements) {
        $eligibility{$id} = [];
        $rejections{$id} = [];
        for my $attempt_id (sort keys %attempts) {
            my $status = result_for($requirements->{$id}, $attempts{$attempt_id});
            next unless defined $status;
            if ($status eq 'eligible') { push @{$eligibility{$id}}, $attempt_id }
            else { push @{$rejections{$id}}, { attempt => $attempt_id, reason => $status } }
        }
    }
    for my $id (sort { @{$eligibility{$a}} <=> @{$eligibility{$b}} || $a cmp $b } keys %$requirements) {
        assign($id, \%eligibility, \%claims, {});
    }
    $allocated{$claims{$_}} = $_ for keys %claims;
    my @rows;
    for my $id (sort keys %$requirements) {
        my $attempt = $allocated{$id};
        my @eligible = map { { attempt => $_, assigned_to => $claims{$_} } } @{$eligibility{$id}};
        push @rows, {
            requirement => $id,
            minimum_credits => $requirements->{$id}{minimum_credits},
            assigned_attempt => defined($attempt) ? $attempts{$attempt} : undef,
            eligible_attempts => \@eligible,
            rejected_attempts => $rejections{$id},
            status => defined($attempt) ? 'met' : @eligible ? 'shared_course_conflict' : 'no_eligible_course',
        };
    }
    my @unmet = map { $_->{requirement} } grep { $_->{status} ne 'met' } @rows;
    return { schema_version => 1, target => $target, requirements => \@rows, unmet_requirements => \@unmet,
        unallocated_attempts => [sort grep { !exists $claims{$_} } keys %attempts],
        met_count => scalar(keys %allocated), requirement_count => scalar(@rows) };
}
my $report = eval {
    open my $file, '<:raw', $path or fail("can't open fixture: $!");
    my $raw = do { local $/; <$file> };
    close $file or fail("can't close fixture: $!");
    my $fixture = eval { $json->decode($raw // '') };
    fail('invalid JSON fixture') if $@;
    audit($fixture);
};
if ($@) { print STDERR "curriculum-equivalence: $@"; exit 2 }
print $json->encode($report);
exit(@{$report->{unmet_requirements}} ? 1 : 0);
