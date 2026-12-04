// Assemble a selected desktop from signed packages, without rebuilding them.
module main

import os
import portlib

const signing_pin = '43AAC57E329A02F244CCF5183EA5049413CA8DCE'
const feed_url = 'https://vinix.divio.city'

fn profile_package(profile string) !string {
	return match profile {
		'desktop' { 'vinix-release-desktop' }
		'plasma' { 'vinix-release-plasma' }
		else { return error('choose the desktop or plasma profile') }
	}
}

fn download(directory string, arch string, name string) ! {
	portlib.run(['curl', '-fsSL', '--proto', '=https', '--proto-redir', '=https', '--retry', '3',
		'--max-time', '120', '-o', directory + '/' + name, feed_url + '/' + arch + '/' + name])!
}

fn build(arch string, assembler string, profile string) ! {
	portlib.architecture(arch)!
	package := profile_package(profile)!
	portlib.require(os.uname().machine == arch, 'assemble on a matching host architecture')!
	tag := os.getenv('VINIX_ISO_TAG')
	portlib.require(tag.starts_with('iso-') && tag.len > 4 && tag[4].is_digit()
		&& tag.bytes().all(it.is_alnum() || it in [`-`, `_`, `.`]), 'invalid ISO tag')!
	temporary := os.getenv('RUNNER_TEMP')
	portlib.require(os.is_abs_path(temporary) && os.is_dir(temporary), 'missing RUNNER_TEMP')!
	work := temporary + '/iso-build'
	out := temporary + '/iso-assets'
	portlib.require(!os.exists(work) && !os.exists(out), 'ISO work or output directory already exists')!
	repo := work + '/repo/' + arch
	client := work + '/client'
	for directory in [work + '/bin', repo, out] { os.mkdir_all(directory)! }
	portlib.run(['tar', '--zstd', '-C', work, '-xf',
		temporary + '/host-tools/vinix-host-tools-ubuntu-24.04-' + arch + '.tar.zst'])!
	os.setenv('PATH', work + '/bin:' + work + '/v:' + os.getenv('PATH'), true)
	os.setenv('VFLAGS', '-gc none', true)
	os.setenv('V', work + '/v/v', true)
	for name in ['feed', 'installed-root', 'stage-image'] {
		folder := if name == 'stage-image' { 'tools' } else { 'tests' }
		portlib.run(['v', '-cc', 'gcc', '-o', work + '/bin/' + name, folder + '/' + name + '.v'])!
	}
	portlib.run(['feed', 'trust', work + '/trust', 'ports/vinix-keyring/vinix-release.asc',
		signing_pin])!
	for name in ['vinix.db', 'vinix.db.sig', 'vinix.files', 'vinix.files.sig'] {
		download(repo, arch, name)!
	}
	portlib.run(['feed', 'install-https', work + '/trust', feed_url, arch, client, '--fakeroot',
		package])!
	portlib.require(portlib.same_bytes(repo + '/vinix.db', client + '/db/sync/vinix.db')!,
		'the live feed changed during installation; use a consistent index')!
	mut versions := map[string]string{}
	for line in os.read_lines('index.tsv')![1..] {
		fields := line.split('\t')
		if fields.len == 3 { versions[fields[0]] = fields[2] }
	}
	installed := portlib.client_packages(client)!
	for name in [package, 'vinix-desktop', 'vinix-kernel', 'limine'] {
		portlib.require(versions[name] != '' && installed[name] == versions[name],
			'the installed package does not match the pinned source index: ' + name)!
		if name in ['vinix-kernel', 'limine'] {
			archive := name + '-' + versions[name] + '-' + arch + '.pkg.tar.zst'
			os.cp(client + '/cache/' + archive, repo + '/' + archive)!
			download(repo, arch, archive + '.sig')!
		}
	}
	root := client + '/root'
	if profile == 'plasma' {
		for name in ['vinix-plasma-init', 'vinix-plasma-session', 'plasma-desktop', 'plasma-workspace',
			'kwin-x11'] {
			portlib.require(installed[name] != '', 'Plasma image is missing ' + name)!
		}
		portlib.require(installed['vinix-desktop-init'] == '' && installed['busybox-init'] == '',
			'the Plasma image contains another init package')!
		portlib.require(os.real_path(root + '/sbin/init') == root + '/usr/libexec/vinix-plasma-init',
			'the Plasma image does not select its packaged PID 1')!
	}
	portlib.require(installed['gcc'] == '' && installed['build-base'] == ''
		&& !os.exists(root + '/usr/bin/gcc') && !os.exists(root + '/usr/bin/g++'),
		'the desktop profile pulled in the full compiler')!
	portlib.run(['stage-image', arch, client, work + '/repo', work + '/prepared',
		work + '/bin/installed-root', signing_pin, '--packaged-boot', '--online-only',
		'--initramfs-only', '--release', tag])!
	listing := portlib.command(['tar', '-tf', work + '/prepared/initramfs.tar'])!
	os.write_file(work + '/initramfs.list', listing)!
	portlib.require(!listing.split_into_lines().any(it.starts_with('./var/lib/vinix/repository/')
		|| it.ends_with('.pkg.tar.zst') || it.ends_with('.pkg.tar.xz') || it.ends_with('.pkg.tar.gz')),
		'the desktop image contains offline package archives')!
	boot := root + '/usr/lib/vinix/boot'
	portlib.require(os.is_executable(root + '/usr/libexec/vinix-boot-update')
		&& os.is_file(root + '/usr/share/libalpm/hooks/90-vinix-boot-update.hook'),
		'the selected kernel has no installed-disk updater')!
	image_arch := if arch == 'x86_64' { 'amd64' } else { 'arm64' }
	firmware := if arch == 'x86_64' { 'BOOTX64.EFI' } else { 'BOOTAA64.EFI' }
	iso := out + '/vinix-' + image_arch + '.iso'
	prefix := if arch == 'x86_64' { 'VINIX_AMD64_' } else { 'VINIX_AARCH64_' }
	mut assemble := ['env', 'VINIX_LIMINE_DIR=' + boot + '/limine',
		prefix + 'ISO_BUILD_DIR=' + work + '/assemble', prefix + 'KERNEL=' + boot + '/vinix',
		prefix + 'INITRAMFS=' + work + '/prepared/initramfs.tar', prefix + 'ISO=' + iso]
	assemble << assembler + '/build-support/build-' + (if arch == 'x86_64' {
		'amd64'
	} else {
		'aarch64'
	}) + '-iso.sh'
	portlib.run(assemble)!
	portlib.run(['xorriso', '-osirrox', 'on', '-indev', iso, '-extract', '/boot/vinix',
		work + '/iso-kernel', '-extract', '/EFI/BOOT/' + firmware, work + '/iso-loader', '-extract',
		'/boot/install-disk.gz', work + '/install-disk.gz'])!
	portlib.require(portlib.same_bytes(work + '/iso-kernel', boot + '/vinix')!
		&& portlib.same_bytes(work + '/iso-loader', boot + '/limine/' + firmware)!,
		'the ISO kernel or UEFI loader differs from its signed package')!
	portlib.redirected(['gzip', '-dc', '--', work + '/install-disk.gz'], work + '/install-disk.raw')!
	esp := work + '/install-disk.raw@@2097152'
	config := portlib.command(['mtype', '-i', esp, '::/limine.conf'])!
	os.write_file(work + '/installed-limine.conf', config)!
	portlib.require('# Vinix boot slots v1' in config.split_into_lines()
		&& 'default_entry: 1' in config.split_into_lines(), 'installed disk lacks managed boot slots')!
	portlib.run(['mcopy', '-i', esp, '::/boot/vinix-a', work + '/installed-kernel'])!
	portlib.run(['cmp', '-n', os.file_size(boot + '/vinix').str(), boot + '/vinix',
		work + '/installed-kernel'])!
	mut packages := []string{cap: installed.len}
	for name, version in installed { packages << name + '\t' + version }
	packages.sort()
	os.write_file(out + '/packages-' + image_arch + '.tsv', 'package\tversion\n' + packages.join('\n') + '\n')!
	ports_sha := portlib.command(['git', 'rev-parse', 'HEAD'])!.trim_space()
	assembler_sha := portlib.command(['git', '-C', assembler, 'rev-parse', 'HEAD'])!.trim_space()
	os.write_file(out + '/build-' + image_arch + '.txt', 'ports_commit=' + ports_sha + '\nassembler_commit=' +
		assembler_sha + '\nindex_sha256=' + portlib.sha(repo + '/vinix.db')! + '\nprofile=' + profile + '\n')!
	os.write_file(out + '/SHA256SUMS', portlib.receipt([
		'vinix-' + image_arch + '.iso',
		'packages-' + image_arch + '.tsv',
		'build-' + image_arch + '.txt',
	], out)!)!
}

fn main() {
	if os.args.len == 3 && os.args[1] == '--profile' {
		println(profile_package(os.args[2]) or {
			eprintln(err)
			exit(2)
		})
		return
	}
	if os.args.len != 4 {
		eprintln('usage: iso-build ARCH ASSEMBLER desktop|plasma')
		exit(2)
	}
	build(os.args[1], os.real_path(os.args[2]), os.args[3]) or {
		eprintln(err)
		exit(1)
	}
}
