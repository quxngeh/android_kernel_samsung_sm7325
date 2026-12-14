// SPDX-License-Identifier: GPL-2.0
#include <linux/fs.h>
#include <linux/init.h>
#include <linux/proc_fs.h>
#include <linux/seq_file.h>
#include <linux/string.h>
#include <asm/setup.h>

static char proc_cmdline[COMMAND_LINE_SIZE];

static void __init patch_cmdline_flag(char *cmd, const char *flag, const char *val)
{
	char *pos = cmd;
	size_t flag_len = strlen(flag);
	size_t val_len = strlen(val);
	size_t old_len, new_len;
	size_t cur_len;
	char *end;

	while ((pos = strstr(pos, flag))) {
		if (pos == cmd || pos[-1] == ' ')
			break;
		pos++;
	}
	if (!pos)
		return;

	end = pos + flag_len;
	while (*end && *end != ' ')
		end++;
	old_len = end - (pos + flag_len);

	cur_len = strlen(cmd);
	new_len = cur_len - old_len + val_len;
	if (new_len >= COMMAND_LINE_SIZE)
		return;

	memmove(pos + flag_len + val_len, end, strlen(end) + 1);
	memcpy(pos + flag_len, val, val_len);
}

static int cmdline_proc_show(struct seq_file *m, void *v)
{
	seq_puts(m, proc_cmdline);
	seq_putc(m, '\n');
	return 0;
}

static int __init proc_cmdline_init(void)
{
	strlcpy(proc_cmdline, saved_command_line, COMMAND_LINE_SIZE);
	patch_cmdline_flag(proc_cmdline, "androidboot.verifiedbootstate=", "green");
	patch_cmdline_flag(proc_cmdline, "androidboot.warranty_bit=", "0");
	proc_create_single("cmdline", 0, NULL, cmdline_proc_show);
	return 0;
}
fs_initcall(proc_cmdline_init);
