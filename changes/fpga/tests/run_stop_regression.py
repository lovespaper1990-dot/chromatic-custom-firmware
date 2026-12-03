#!/usr/bin/env python3
"""Recheck the Game Boy STOP output and CPU/cart restore at both speeds."""
import os
from pathlib import Path
import re
from shutil import copyfile
import subprocess
from tempfile import TemporaryDirectory
from xml.etree.ElementTree import parse


def run(command, cwd, stdout=None):
    subprocess.run(command, cwd=cwd, stdout=stdout, check=True)


tests = Path(__file__).resolve().parent
project = tests.parent / 'esp32t'
core = project / 'src/rtl/EMU/CORE'
cart = core.parent / 'cart.v'
standard = ['--std=08', '-fsynopsys']
library = os.environ.get('IVERILOG_LIB')
ivl = ['iverilog', *(['-B', library] if library else []), '-g2012']
vvp = ['vvp', *(['-M', library] if library else [])]

with TemporaryDirectory() as temp:
    work = Path(temp)
    vhdl = []
    for node in parse(project / 'evt1_x2.gprj').findall('.//File'):
        if node.get('type') == 'file.vhdl' and node.get('enable') == '1':
            source = project / node.get('path')
            copyfile(source, work / source.name)
            vhdl.append(source.name)
    # Test the real fast decode expression without using simulator-specific
    # hierarchical access to internal CPU registers.
    rtl = (core / 'T80/T80.vhd').read_text()
    decode = re.search(r'^\s*gb_stop_decode :.*?end generate gb_stop_decode;', rtl, re.M | re.S)
    if decode is None:
        raise SystemExit('The Game Boy STOP decode block is missing.')
    subject = work / 'gb_stop_test_subject.vhd'
    subject.write_text('''library ieee;
use ieee.std_logic_1164.all;
entity gb_stop_test_subject is
    port (DInst, IR : in std_logic_vector(7 downto 0);
          ISet : in std_logic_vector(1 downto 0);
          updateIR : in std_logic; Stop : out std_logic);
end entity;
architecture rtl of gb_stop_test_subject is
    constant Mode : integer := 3;
begin
''' + decode[0] + '\nend architecture;\n')
    test_name = 'stop_decode_equivalence_tb'
    copyfile(tests / (test_name + '.vhd'), work / (test_name + '.vhd'))
    run(['ghdl', '-i', *standard, *vhdl, subject.name, test_name + '.vhd'], work)
    for unit in (test_name, 'gbse', 'speedcontrol', 'gb_savestates', 'gb_statemanager'):
        run(['ghdl', '-m', *standard, unit], work)
    run(['ghdl', '-r', *standard, test_name, '--assert-level=error'], work)

    for unit in ('gbse', 'speedcontrol', 'gb_savestates', 'gb_statemanager'):
        generics = (['-gSoftmap_SaveState_ADDR=58720256', '-gSoftmap_Rewind_ADDR=33554432']
                    if unit == 'gb_statemanager' else [])
        with (work / (unit + '.v')).open('w') as netlist:
            run(['ghdl', '--synth', *standard, '--out=verilog', *generics, unit], work, netlist)
    for auto_capture in (0, 1):
        run([*ivl, f'-Psnapshot_cart_cpu_tb.AUTO_CAPTURE={auto_capture}',
             '-s', 'snapshot_cart_cpu_tb', '-o', 'cart_cpu', tests / 'snapshot_cart_cpu_tb.sv',
             'gbse.v', cart, 'speedcontrol.v', 'gb_savestates.v', 'gb_statemanager.v'], work)
        run([*vvp, 'cart_cpu'], work)
    run([*ivl, '-s', 'snapshot_cart_sleep_cpu_tb', '-o', 'cart_sleep_cpu',
         tests / 'snapshot_cart_sleep_cpu_tb.sv', 'gbse.v', cart, 'speedcontrol.v'], work)
    run([*vvp, 'cart_sleep_cpu'], work)
    run([*ivl, '-i', '-s', 'virtual_cart_quiesce_tb', '-o', 'virtual_quiesce',
         tests / 'virtual_cart_quiesce_tb.sv', tests / 'snapshot_palette_tb.sv', 'gbse.v',
         core / 'gb.v'], work)
    run([*vvp, 'virtual_quiesce'], work)
