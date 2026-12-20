# Shared by Formula/xymon-server.rb and Formula/xymon-client.rb.
#
# NOTE: the formulas must require this from inside `def install`, NOT at the
# top of the file: Homebrew re-loads the formula for the postinstall step
# from the copy stored in the keg (.brew/<name>.rb), where the tap's lib/
# does not exist, so a top-level require_relative breaks `brew postinstall`.
module XymonEtc
  module_function

  # Persist a keg config dir into Homebrew's #{etc} and symlink it back.
  #
  # configure bakes the versioned keg path into the configs, which would
  # dangle after a version bump, so every file in the tree (top level and
  # nested) is rewritten to the stable opt_prefix path first (binary-safe:
  # the files are not guaranteed UTF-8-clean). Installing into #{etc} at
  # install time hands the files to Homebrew's config protection:
  # user-edited files are never overwritten, and changed upstream defaults
  # land alongside as *.default. Directories are mirrored with mkpath so
  # empty include dirs (combo.d, tasks.d ...) survive the move. The server
  # and client formulas pass separate dst dirs (etc/xymon vs
  # etc/xymon-client) so a machine switched between the (conflicting) roles
  # does not mix the two config sets.
  #
  # Homebrew's protection replaces a kept file only when it is identical to
  # the new one; a file the user never edited but upstream changed would
  # otherwise freeze at the version first installed, with every later
  # version beside it as *.default. So a copy of what each install shipped is
  # kept under dst_etc/.shipped, and a kept file still identical to that copy
  # is removed before the install, which then puts the new file in its place
  # and drops the *.default a previous upgrade left for it. A file the user
  # edited differs from the copy and is left alone, as before. The copy is
  # taken after the path rewrite, as the kept file was.
  #
  # Not in a drop-in directory, though. Xymon reads every file of a *.d
  # directory as configuration, whatever its name: lib/stackio.c skips
  # dot-files and a few rpm and dpkg leftovers, and *.default is not one of
  # them. A tasks.d/rotatelogs.cfg.default would be read after the
  # rotatelogs.cfg the user edited and replace its task. So an edited file
  # there gets no *.default beside it -- the new version is under .shipped,
  # outside every *.d -- and one left by an earlier install is removed.
  def persist_etc(formula, keg_etc, dst_etc)
    shipped = dst_etc/".shipped"
    entries = keg_etc.find.reject { |p| p == keg_etc }
    entries.each do |f|
      f.binwrite(f.binread.gsub(formula.prefix.to_s, formula.opt_prefix.to_s)) if f.file?
    end
    entries.each do |p|
      rel = p.relative_path_from(keg_etc)
      if p.directory?
        (dst_etc/rel).mkpath
      elsif p.file?
        kept = dst_etc/rel
        if kept.file? && (shipped/rel).file? && FileUtils.identical?(kept, shipped/rel) &&
           !FileUtils.identical?(kept, p)
          kept.unlink
          default = Pathname.new("#{kept}.default")
          default.unlink if default.file?
        end
        (shipped/rel).dirname.mkpath
        FileUtils.cp p, shipped/rel
        if rel.dirname.each_filename.any? { |d| d.end_with?(".d") }
          default = Pathname.new("#{kept}.default")
          default.unlink if default.file?
          next if kept.file? && !FileUtils.identical?(kept, p)
        end
        kept.parent.install p
      end
    end
    keg_etc.rmtree
    keg_etc.parent.install_symlink dst_etc => keg_etc.basename.to_s
  end

  # Keep a keg directory's contents in the var tree, and make the keg path a
  # symlink to it, so that what Xymon and the admin write there outlives the
  # keg, which every reinstall and version bump replaces.
  #
  # What the keg ships in the directory moves over. With replace it takes
  # the place of a copy that is there, for Xymon's own code, which has to
  # follow the version; without, a name that is there already is kept, so
  # nothing the admin or Xymon wrote is ever overwritten or removed.
  #
  # Called from `install`, not from post_install, which Homebrew has
  # deprecated: the install step may write #{var} as it may #{etc}, and
  # these formulae are always built from source, so `install` always runs
  # on the Mac that keeps the state.
  def keep_in_var(keg_dir, keep, replace: false)
    keep.mkpath
    if keg_dir.directory? && !keg_dir.symlink?
      keg_dir.children.each do |c|
        dst = keep/c.basename
        FileUtils.rm_r(dst) if replace && (dst.exist? || dst.symlink?)
        next if dst.exist? || dst.symlink?

        FileUtils.mv(c, dst)
      end
    end
    FileUtils.rm_r(keg_dir) if keg_dir.exist? || keg_dir.symlink?
    keg_dir.parent.mkpath
    FileUtils.ln_s(keep, keg_dir)
  end
end
