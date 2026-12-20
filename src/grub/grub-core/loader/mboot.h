/*
 * mboot command-layer augmentation (linux/initrd).
 *
 * Shared by loader/efi/linux.c (EFI stub / LoadFile2 path) and
 * loader/i386/linux.c (x86 legacy path, also aliased as
 * grub_cmd_linux_x86_legacy / grub_cmd_initrd_x86_legacy).
 */

#ifndef GRUB_MBOOT_H
#define GRUB_MBOOT_H 1

#include <grub/env.h>
#include <grub/misc.h>
#include <grub/err.h>

static int
mboot_mode_is_linux (void)
{
  const char *mode = grub_env_get ("mboot_mode");
  return mode && grub_strcmp (mode, "linux") == 0;
}

static int
mboot_debug_on (void)
{
  const char *d = grub_env_get ("mboot_debug");
  return d && (grub_strcmp (d, "1") == 0
	       || grub_strcmp (d, "yes") == 0
	       || grub_strcmp (d, "true") == 0);
}

static int
mboot_arg_has_prefix (int argc, char *argv[], const char *prefix)
{
  int i;
  grub_size_t len = grub_strlen (prefix);

  for (i = 1; i < argc; i++)
    if (grub_strncmp (argv[i], prefix, len) == 0)
      return 1;
  return 0;
}

static int
mboot_arg_has_exact (int argc, char *argv[], const char *value)
{
  int i;

  for (i = 1; i < argc; i++)
    if (grub_strcmp (argv[i], value) == 0)
      return 1;
  return 0;
}

/*
 * Append (before a lone "---" or "--" token, if present):
 *   rdinit=/mboot/init
 *   mboot.iso= / mboot.fs_uuid= / mboot.family= / mboot.ver= [/ mboot.debug=1]
 *   family fallback: live-media=/dev/loop7 | root=live:/dev/loop7 | archisodevice=/dev/loop7
 * casper: an ISO-native iso-scan/filename= or live-media= is removed and
 * replaced by live-media=/dev/loop7 so casper mounts mboot's read-only loop7
 * directly (iso-scan/filename= rw-mounts the source partition and creates a
 * writable loop over the ISO file, which breaks shutdown fsync once its
 * userspace backing is gone).
 * "--" is the kernel's init-argument separator: parameters after it are not
 * parsed by the kernel (e.g. rdinit= would be ignored), so the added options
 * must go before it as well as before Ubuntu's "---".
 * Only active when mboot_mode=linux. Idempotent for repeated invocation.
 */
static grub_err_t
mboot_augment_linux_argv (int *argc_in, char ***argv_in)
{
  int argc = *argc_in;
  char **argv = *argv_in;
  const char *iso, *fs_uuid, *family, *ver;
  char *add[12];
  char **out;
  int nadd = 0;
  int i, sep = -1, out_argc;
  int nrem = 0;
  int is_casper;

  if (!mboot_mode_is_linux () || argc < 1)
    return GRUB_ERR_NONE;

  iso = grub_env_get ("mboot_vfile");
  fs_uuid = grub_env_get ("mboot_fs_uuid");
  family = grub_env_get ("mboot_family");
  ver = grub_env_get ("mboot_ver");
  is_casper = family && grub_strcmp (family, "casper") == 0
              && iso && *iso;

  if (!mboot_arg_has_prefix (argc, argv, "rdinit="))
    add[nadd++] = grub_strdup ("rdinit=/mboot/init");
  if (iso && *iso && !mboot_arg_has_prefix (argc, argv, "mboot.iso="))
    add[nadd++] = grub_xasprintf ("mboot.iso=%s", iso);
  if (fs_uuid && *fs_uuid && !mboot_arg_has_prefix (argc, argv, "mboot.fs_uuid="))
    add[nadd++] = grub_xasprintf ("mboot.fs_uuid=%s", fs_uuid);
  if (family && *family && !mboot_arg_has_prefix (argc, argv, "mboot.family="))
    add[nadd++] = grub_xasprintf ("mboot.family=%s", family);
  if (!mboot_arg_has_prefix (argc, argv, "mboot.ver="))
    add[nadd++] = grub_xasprintf ("mboot.ver=%s", ver && *ver ? ver : "1");
  if (mboot_debug_on ()
      && !mboot_arg_has_prefix (argc, argv, "mboot.debug="))
    add[nadd++] = grub_strdup ("mboot.debug=1");
  if (mboot_debug_on ()
      && !mboot_arg_has_prefix (argc, argv, "console=ttyS0"))
    add[nadd++] = grub_strdup ("console=ttyS0,115200");

  /* Family fallback parameters (mechanism B). */
  if (is_casper)
    add[nadd++] = grub_strdup ("live-media=/dev/loop7");
  else if (family && grub_strcmp (family, "dracut") == 0
	   && !mboot_arg_has_exact (argc, argv, "root=live:/dev/loop7"))
    add[nadd++] = grub_strdup ("root=live:/dev/loop7");
  else if (family && grub_strcmp (family, "archiso") == 0
	   && !mboot_arg_has_prefix (argc, argv, "archisodevice="))
    add[nadd++] = grub_strdup ("archisodevice=/dev/loop7");

  if (nadd == 0)
    return GRUB_ERR_NONE;

  for (i = 1; i < argc; i++)
    if (grub_strcmp (argv[i], "---") == 0
	|| grub_strcmp (argv[i], "--") == 0)
      {
	sep = i;
	break;
      }

  out_argc = argc + nadd;
  out = (char **) grub_malloc ((out_argc + 1) * sizeof (char *));
  if (!out)
    return GRUB_ERR_OUT_OF_MEMORY;

  {
    int k = 1;
    int limit = (sep >= 0) ? sep : argc;

    out[0] = argv[0];
    for (i = 1; i < limit; i++)
      {
        if (is_casper
            && (grub_strncmp (argv[i], "iso-scan/filename=", 18) == 0
                || grub_strncmp (argv[i], "live-media=", 11) == 0))
          {
            nrem++;
            continue;
          }
        out[k++] = argv[i];
      }
    for (i = 0; i < nadd; i++)
      out[k++] = add[i];
    for (i = limit; i < argc; i++)
      {
        if (is_casper
            && (grub_strncmp (argv[i], "iso-scan/filename=", 18) == 0
                || grub_strncmp (argv[i], "live-media=", 11) == 0))
          {
            nrem++;
            continue;
          }
        out[k++] = argv[i];
      }
    out[k] = 0;
  }

  *argc_in = out_argc - nrem;
  *argv_in = out;
  return GRUB_ERR_NONE;
}

/*
 * Prepend the payload cpio to the initrd file list on the Linux path.
 * Idempotent: if the payload path is already present (e.g. EFI path was
 * augmented and then fell back to the legacy loader), do nothing.
 */
static grub_err_t
mboot_prepend_initrd_argv (int *argc_in, char ***argv_in)
{
  int argc = *argc_in;
  char **argv = *argv_in;
  const char *payload;
  char **out;
  int i;

  if (!mboot_mode_is_linux () || argc < 1)
    return GRUB_ERR_NONE;

  payload = grub_env_get ("mboot_payload");
  if (!payload || !*payload)
    return GRUB_ERR_NONE;

  for (i = 0; i < argc; i++)
    if (grub_strcmp (argv[i], payload) == 0)
      return GRUB_ERR_NONE;

  out = (char **) grub_malloc ((argc + 2) * sizeof (char *));
  if (!out)
    return GRUB_ERR_OUT_OF_MEMORY;

  out[0] = (char *) payload;
  for (i = 0; i < argc; i++)
    out[i + 1] = argv[i];
  out[argc + 1] = 0;

  *argc_in = argc + 1;
  *argv_in = out;
  return GRUB_ERR_NONE;
}

#endif /* GRUB_MBOOT_H */