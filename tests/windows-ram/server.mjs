import {createApp} from './app.mjs';
import {openDatabase} from './db.mjs';
import {liveKit} from './livekit.mjs';
const webDir = new URL('../app/native/dfn/vendor/DeepFilterNet', import.meta.url);
import {fileURLToPath} from 'node:url';
import express from 'express';
const server = express();
server.use('/dfn', express.static(fileURLToPath(new URL(webDir.href + '/models'))));
// Synthetic 1080p60 source for a local receiver. This never captures a desktop.
import {Room, LocalVideoTrack, TrackPublishOptions, TrackSource, VideoCodec, VideoSource, VideoBufferType, VideoFrame} from '@livekit/rtc-node';
const localKeys={url:'ws://127.0.0.1:7880',apiKey:'devkey',apiSecret:'secret'};
const apiKeyset=liveKit(localKeys);
let stopStream;
async function startScreen(room, codec) {
  if(stopStream) await stopStream();
  const link=new Room();
  await link.connect(localKeys.url,apiKeyset.joinToken(room,'paint','Color test'),{autoSubscribe:false});
  const w=1920, h=1080;
  const source=new VideoSource(w,h);
  const track=LocalVideoTrack.createVideoTrack('synthetic-screen',source);
  await link.localParticipant.publishTrack(track,new TrackPublishOptions({
    source:TrackSource.SOURCE_SCREENSHARE,videoCodec:VideoCodec[codec],
    videoEncoding:{maxBitrate:12000000,maxFramerate:60},simulcast:false
  }));
  const n=w*h;
  const bytes=new Uint8Array(n*3/2);
  // BT.601 red above, blue below, and a moving white strip.
  bytes.fill(81,0,n/2); bytes.fill(41,n/2,n);
  bytes.fill(90,n,n+n/8); bytes.fill(240,n+n/8,n+n/4);
  bytes.fill(240,n+n/4,n+n*3/8); bytes.fill(110,n+n*3/8);
  const input=new VideoFrame(bytes,w,h,VideoBufferType.I420);
  let frame=0;
  let previous=0;
  function paint() {
    const stripe=(++frame*16)%(w-64);
    for(let i=0;i<36;i++){
      const row=(h/2-18+i)*w;
      bytes.fill(i<18?81:41,row+previous,row+previous+64);
      bytes.fill(235,row+stripe,row+stripe+64);
    }
    previous=stripe;
    source.captureFrame(input);
  }
  paint();
  const start=Date.now();
  const timer=setInterval(paint,1000/60);
  stopStream=async ()=>{
    stopStream=undefined; clearInterval(timer);
    const sent=frame;
    console.log('Published',codec,sent,'input frames in',Date.now()-start,'ms');
    await link.disconnect(); await track.close(true);
  };
  return 'published';
}
server.post('/check/:what/:id', async(req,res)=>{
  try{
    if(req.params.what==='stop') { await stopStream?.(); }
    else if(['AV1','VP8'].includes(req.params.what)) await startScreen('room_'+req.params.id,req.params.what);
    else return res.sendStatus(400);
    res.sendStatus(200);
  }catch(e){console.warn('test stream',String(e).slice(0,200));res.sendStatus(500)}
});
server.use(createApp({db:openDatabase(':memory:'), liveKit:liveKit({url:'ws://127.0.0.1:7880',apiKey:'devkey',apiSecret:'secret'}),guests:true,attemptsPerMinute:1000,messagesPer10s:500,legal:{email:'test@example.com'}}));
server.listen(8098,'127.0.0.1');
