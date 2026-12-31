#!/usr/bin/python3
"""Single-turn, tool-free mock of the Codex stdio protocol."""
import json
import sys


def read():
    return json.loads(sys.stdin.readline())


def send(**kwargs):
    print(json.dumps(kwargs), flush=True)


if len(sys.argv)==1:
    packet=read()
    assert '方法摘记' in packet['system'] and json.loads(packet['user'])['text']=='测试适配器'
    print('请检查适配器的回复。')
    sys.exit()
assert sys.argv[1:3]==['app-server','--stdio']
assert read()['method']=='initialize'
send(id=1,result={})
start=read()['params']
assert start['isolatedDynamicTools'] and start['ephemeral']
assert not start['dynamicTools'] and not start['environments']
assert '方法摘记' in start['developerInstructions']
send(id=2,result={'thread':{'ephemeral':True,'id':'test'},'isolatedDynamicTools':True})
msg=read()['params']['input']
assert len(msg)==1
raw=json.loads(msg[0]['text'])['text']
assert raw in ('测试适配器','模拟取消')
if raw=='模拟取消':
    import time
    time.sleep(6)
send(id=3,result={})
send(method='item/completed',params={'item':{'type':'agentMessage','text':'请检查适配器的回复。'}})
send(method='turn/completed',params={'turn':{'status':'completed'}})
